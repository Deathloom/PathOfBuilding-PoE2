-- Path of Building
--
-- Module: Build Import (Path of Exile 2 BuildPlanner)
-- Deathloom fork (Orbhoarder, 11 Dec 2026): the reverse of BuildExportPoE2. Turns one or
-- more in-game BuildPlanner .build files (GGG's JSON format, also what Mobalytics'
-- "Download Build File" gives, one file per guide variant) into a PoB build XML: one
-- loadout (tree + skill set + item set, same title) per file. Passives map by the tree's
-- node stringId (GGG's PassiveSkills id), gems by their game id, slots by
-- data.buildFileInventorySlotMap. Items in a .build are only text, so they become slot
-- notes and the build's Notes, not real items.
-- See: https://www.pathofexile.com/developer/docs/game#buildplanner
-- cspell:ignore Mobalytics Deathloom Orbhoarder evel uality maxroll

local ipairs = ipairs
local pairs = pairs
local type = type
local tostring = tostring
local tonumber = tonumber
local t_insert = table.insert
local t_concat = table.concat
-- Deathloom fork: as BuildExportPoE2.AttributeColours (the guide sites' colours)
local ATTRIBUTE_COLOURS = {
	Strength = "200, 103, 110",
	Dexterity = "134, 189, 163",
	Intelligence = "162, 207, 251",
}
local t_sort = table.sort
local m_max = math.max
local m_min = math.min

local dkjson = require "dkjson"

local M = {}

M.MAX_FILES = 20
M.MAX_BYTES = 1024 * 1024
local MAX_LIST = 400

local function str(v, maxLen)
	if type(v) ~= "string" then return nil end
	v = v:gsub("[%z\1-\8\11\12\14-\31]", "")
	if maxLen and #v > maxLen then v = v:sub(1, maxLen) end
	return v
end

-- PoE2 Custom Text markup ("<bold>{text}", "<rgb(1,2,3)>{text}") to plain text
local function plainText(s)
	s = str(s, 4000)
	if not s then return nil end
	for _ = 1, 8 do
		local n
		s, n = s:gsub("<[%w%(%), ]*>{([^{}]*)}", "%1")
		if n == 0 then break end
	end
	return (s:gsub("[{}]", ""))
end

local function slug(s)
	return (tostring(s or ""):lower():gsub("[^%w]+", "-"):gsub("^%-+", ""):gsub("%-+$", ""))
end

--- Decode a .build file's text. Returns the table, or nil and a message.
function M.Parse(text)
	if type(text) ~= "string" or text == "" then return nil, "empty file" end
	if #text > M.MAX_BYTES then return nil, "file too large" end
	text = text:gsub("^\239\187\191", "")
	local ok, root = pcall(dkjson.decode, text)
	if not ok or type(root) ~= "table" then return nil, "not a build planner file (bad JSON)" end
	if type(root.passives) ~= "table" and type(root.skills) ~= "table" and type(root.inventory_slots) ~= "table" then
		return nil, "not a build planner file (no passives, skills or items)"
	end
	return root
end

-- "Lvl 1-23 - Name" / "Level 46 to 65" -> 23 / 65; nil when the name has no level range
local function nameLevel(name)
	local lower = tostring(name or ""):lower()
	local a, b = lower:match("lv?l?%.?%s*(%d+)%s*%-%s*(%d+)")
	if not a then a, b = lower:match("level%s*(%d+)%s*[%-to]+%s*(%d+)") end
	b = tonumber(b)
	if b and b >= 1 and b <= 100 then return b end
end

local function treeLookups(tree)
	local byStringId = { }
	for id, node in pairs(tree.nodes) do
		if type(id) == "number" and id < 65536 and node.stringId and node.stringId ~= "" then
			byStringId[node.stringId] = id
		end
	end
	local ascByKey = { }
	for classId, class in pairs(tree.classes) do
		for ascendClassId, asc in pairs(class.classes or { }) do
			local entry = { classId = classId, class = class, ascendClassId = ascendClassId, asc = asc }
			if asc.internalId then ascByKey[asc.internalId:lower()] = entry end
			if asc.name then ascByKey[slug(asc.name)] = entry end
		end
	end
	return byStringId, ascByKey
end

local function findAscendancy(root, ascByKey)
	local key = str(root.ascendancy, 100)
	if key and ascByKey[key:lower()] then return ascByKey[key:lower()] end
	if key and ascByKey[slug(key)] then return ascByKey[slug(key)] end
	-- passive ids carry it too: "AscendancyDuelist1Style1Choice1Small3"
	for _, p in ipairs(type(root.passives) == "table" and root.passives or { }) do
		local id = type(p) == "table" and str(p.id, 200) or str(p, 200)
		local internal = id and id:match("^Ascendancy(%a+%d+%a?)%u")
		if internal and ascByKey[internal:lower()] then return ascByKey[internal:lower()] end
	end
end

-- "Metadata/Items/Gem/SkillGemFrostBomb" -> "Frost Bomb", "SupportGemRageThree" -> "Rage III":
-- shown (as an unknown gem) when this PoB version doesn't have the gem yet
local numerals = { One = "I", Two = "II", Three = "III", Four = "IV", Five = "V" }
local function prettyGemName(gameId)
	local tail = tostring(gameId):match("([^/]+)$") or ""
	tail = tail:gsub("^SkillGem", ""):gsub("^SupportGem", ""):gsub("Support$", "")
	local suffix = ""
	for word, numeral in pairs(numerals) do
		if tail:match(word .. "$") and #tail > #word then
			tail = tail:sub(1, -#word - 1)
			suffix = " " .. numeral
			break
		end
	end
	return (tail:gsub("(%l)(%u)", "%1 %2"):gsub("(%u)(%u%l)", "%1 %2")) .. suffix
end

local function gemAttribs(gameId, text, isSupport)
	local gem = data.gemsByGameId[gameId]
	local gemData
	for _, variant in pairs(gem or { }) do gemData = variant break end
	local level = text and tonumber(text:match("[Ll]evel%s*(%d+)"))
	local quality = text and tonumber(text:match("(%d+)%%%s*[Qq]uality"))
	return {
		elem = "Gem",
		attrib = {
			gemId = gameId,
			-- an unknown gem keeps its gemId; SkillsTab then only matches it by exact name
			nameSpec = gemData and gemData.nameSpec or prettyGemName(gameId),
			skillId = gemData and gemData.grantedEffectId or nil,
			level = tostring(m_min(40, m_max(1, level or (isSupport and 1 or 20)))),
			quality = tostring(m_min(30, m_max(0, quality or 0))),
			enabled = "true",
		}
	}, gemData ~= nil
end

local function slotNames()
	local bySlot = { }
	for pobSlot, mapping in pairs(data.buildFileInventorySlotMap) do
		bySlot[mapping.id .. ":" .. tostring(mapping.slot_x or 0)] = pobSlot
	end
	-- Deathloom fork (12 Dec 2026): Mobalytics' files put charms in "Charm1" (slot_x 0-2);
	-- GGG's slot table has them in Flask1 at slot_x 2-4
	for i = 1, 3 do
		if data.buildFileInventorySlotMap["Charm " .. i] then
			bySlot["Charm1:" .. (i - 1)] = bySlot["Charm1:" .. (i - 1)] or ("Charm " .. i)
			-- 13 Dec 2026: maxroll's files (and our export) put them in Trinket1 at slot_x 2-4
			bySlot["Trinket1:" .. (i + 1)] = bySlot["Trinket1:" .. (i + 1)] or ("Charm " .. i)
		end
	end
	return bySlot
end

-- Guides sometimes leave a gap (a missing attribute node) in the tree, and PoB drops every
-- node that doesn't link to the class start. Fill gaps of at most MAX_GAP small nodes (never
-- a notable or keystone: that would be a choice the guide didn't make), at most MAX_FILL in
-- all. Returns the added node ids and the wanted ones still not linked (PoB drops those).
local MAX_FILL = 6
local MAX_GAP = 2
-- Deathloom fork (13 Dec 2026): the export (BuildExportPoE2) uses it too, with its own limits,
-- for a build that PoB holds on an older tree
local function fillGaps(tree, startId, nodeIds, maxGap, maxFill)
	local MAX_GAP, MAX_FILL = maxGap or MAX_GAP, maxFill or MAX_FILL
	if not startId or not tree.nodes[startId] then return { }, { } end
	local want = { }
	for _, id in ipairs(nodeIds) do
		local node = tree.nodes[id]
		if node and not node.ascendancyName then want[id] = true end
	end
	local function walkable(node)
		return node and not node.ascendancyName and node.type ~= "ClassStart" and node.type ~= "AscendClassStart"
			and node.type ~= "Mastery" and node.type ~= "Notable" and node.type ~= "Keystone"
			and not node.isNotable and not node.isKeystone and not node.isOnlyImage
	end
	local have = { [startId] = true }
	local added = { }
	while true do
		-- everything wanted that already links up
		local stack = { }
		for id in pairs(have) do t_insert(stack, id) end
		while #stack > 0 do
			local id = table.remove(stack)
			for _, other in ipairs(tree.nodes[id].linkedId or { }) do
				if want[other] and not have[other] then
					have[other] = true
					t_insert(stack, other)
				end
			end
		end
		local left = false
		for id in pairs(want) do if not have[id] then left = true break end end
		if not left or #added >= MAX_FILL then break end
		-- shortest path from the linked part to any wanted node through other nodes
		local prev, queue, head, found = { }, { }, 1, nil
		for id in pairs(have) do prev[id] = false t_insert(queue, id) end
		while head <= #queue and not found do
			local id = queue[head]
			head = head + 1
			for _, other in ipairs(tree.nodes[id].linkedId or { }) do
				if prev[other] == nil then
					prev[other] = id
					if want[other] and not have[other] then
						found = other
						break
					end
					if walkable(tree.nodes[other]) then t_insert(queue, other) end
				end
			end
		end
		if not found then break end
		local path = { }
		local cur = prev[found]
		while cur and not have[cur] do
			t_insert(path, cur)
			cur = prev[cur]
		end
		if #path == 0 or #path > MAX_GAP or #added + #path > MAX_FILL then break end
		for _, id in ipairs(path) do
			want[id] = true
			t_insert(added, id)
		end
	end
	local unlinked = { }
	for id in pairs(want) do
		if not have[id] then t_insert(unlinked, id) end
	end
	t_sort(unlinked)
	return added, unlinked
end

M.FillGaps = fillGaps

--- files: { { name = <file name>, build = <table from M.Parse> }, ... } (one loadout each).
--- Returns the build XML text and a report { loadouts, missingPassives, addedPassives,
--- unlinkedPassives, missingGems, className, ascendancy }.
function M.ToXml(files, buildName)
	if type(files) ~= "table" or #files == 0 then return nil, "no build planner files" end
	-- levelling files first (by their level range), the rest (endgame) after in the given
	-- order: the last loadout is the active one, PoB's end goal
	local ordered = { }
	for i, f in ipairs(files) do
		local root = f.build or { }
		t_insert(ordered, { f = f, i = i, level = nameLevel(str(root.name, 100)) or nameLevel(f.name) or 1000 })
	end
	t_sort(ordered, function(a, b)
		if a.level ~= b.level then return a.level < b.level end
		return a.i < b.i
	end)
	files = { }
	for _, o in ipairs(ordered) do t_insert(files, o.f) end
	local tree = main:LoadTree(latestTreeVersion)
	local byStringId, ascByKey = treeLookups(tree)
	local bySlot = slotNames()
	local report = { loadouts = { }, missingPassives = { }, missingGems = { }, addedPassives = { }, unlinkedPassives = { } }
	local seenMissing = { }

	-- one class for the whole build: the first file that names (or implies) an ascendancy
	local ascEntry
	for _, f in ipairs(files) do
		ascEntry = ascEntry or findAscendancy(f.build, ascByKey)
	end

	local specs, skillSets, itemSets, notes = { }, { }, { }, { }
	local author, link
	local maxLevel = 1
	local loadoutIndex = 0
	for _, f in ipairs(files) do
		local root = f.build
		local passives = type(root.passives) == "table" and root.passives or { }
		local skills = type(root.skills) == "table" and root.skills or { }
		local slots = type(root.inventory_slots) == "table" and root.inventory_slots or { }
		if #passives > 0 or #skills > 0 or #slots > 0 then
			loadoutIndex = loadoutIndex + 1
			author = author or str(root.author, 100)
			link = link or str(root.link, 300)
			local name = str(root.name, 100) or str(f.name, 100) or ("Loadout " .. loadoutIndex)
			name = name:gsub("%.build$", "")
			local level = nameLevel(name) or nameLevel(f.name)
			-- "Level 23" in the title: Orbhoarder's levelling plan and PoB's own loadout
			-- matching use it; an untitled-level loadout is the end goal
			local title = level and ("Level " .. level .. ": " .. name) or name

			-- passives
			local nodeIds, weaponSets = { }, { }
			local seenNode = { }
			local nonAscendancy = 0
			for i, p in ipairs(passives) do
				if i > MAX_LIST then break end
				local id = type(p) == "table" and str(p.id, 200) or str(p, 200)
				local nodeId = id and byStringId[id]
				if nodeId and not seenNode[nodeId] then
					seenNode[nodeId] = true
					t_insert(nodeIds, nodeId)
					if not tree.nodes[nodeId].ascendancyName then nonAscendancy = nonAscendancy + 1 end
					local ws = type(p) == "table" and tonumber(p.weapon_set)
					if ws and ws >= 1 and ws <= 3 then
						weaponSets[ws] = weaponSets[ws] or { }
						t_insert(weaponSets[ws], nodeId)
					end
				elseif id and not nodeId and not seenMissing["p" .. id] then
					seenMissing["p" .. id] = true
					t_insert(report.missingPassives, id)
				end
			end
			local startId = ascEntry and ascEntry.class.startNodeId
			local added, unlinked = fillGaps(tree, startId, nodeIds)
			for _, id in ipairs(unlinked) do
				local node = tree.nodes[id]
				if not seenMissing["u" .. id] then
					seenMissing["u" .. id] = true
					t_insert(report.unlinkedPassives, (node.dn or node.name or "?") .. " (" .. (node.stringId or id) .. ")")
				end
			end
			for _, id in ipairs(added) do
				t_insert(nodeIds, id)
				nonAscendancy = nonAscendancy + 1
				local added = tree.nodes[id].stringId ~= "" and tree.nodes[id].stringId or tostring(id)
				if not seenMissing["a" .. id] then
					seenMissing["a" .. id] = true
					t_insert(report.addedPassives, (tree.nodes[id].dn or tree.nodes[id].name or added) .. " (" .. added .. ")")
				end
			end
			-- Deathloom fork (13 Dec 2026): the file's order is its allocation order ("Allocation
			-- Step #N" in the guide sites' files), and one level range on every passive is the
			-- stage this file is for; both kept in <BuildPlanner> for the export
			local plannerOrder = t_concat(nodeIds, ",")
			-- the attribute picked on each Attribute passive: the guide sites only show it in
			-- the step before ("Next node: Attribute (<rgb(134, 189, 163)>{Attribute})", green
			-- for Dexterity); without it PoB gives every one Strength
			local attrNodes = { Strength = { }, Dexterity = { }, Intelligence = { } }
			local hasAttr = false
			local variantPicks = { }
			for i, p in ipairs(passives) do
				if i >= MAX_LIST then break end
				local text = type(p) == "table" and type(p.additional_text) == "string" and p.additional_text or ""
				local r, g, b = text:match("Next node: Attribute %(<rgb%((%d+),%s*(%d+),%s*(%d+)%)>")
				local nextP = passives[i + 1]
				local nextId = nextP and byStringId[type(nextP) == "table" and str(nextP.id, 200) or str(nextP, 200) or ""]
				-- a choice passive names its pick: "Option: <rgb(…)>{Acidic Concoction} is recommended"
				local thisId = byStringId[type(p) == "table" and str(p.id, 200) or str(p, 200) or ""]
				local thisNode = thisId and tree.nodes[thisId]
				local optionName = text:match("Option:}}.-<rgb%([^)]*%)>{(.-)} is recommended")
				if thisNode and thisNode.isMultipleChoiceVariant and optionName then
					for _, option in ipairs(thisNode.options or { }) do
						if (option.name or option.dn) == optionName and option.effectId then
							t_insert(variantPicks, { elem = "VariantOverride", attrib = { nodeId = tostring(thisId), effectId = tostring(option.effectId) } })
							hasAttr = true
						end
					end
				end
				if r and nextId and tree.nodes[nextId] and tree.nodes[nextId].isAttribute then
					local colour = r .. ", " .. g .. ", " .. b
					for name, c in pairs(ATTRIBUTE_COLOURS) do
						if c == colour then t_insert(attrNodes[name], nextId); hasAttr = true end
					end
				end
			end
			local plannerFrom, plannerTo
			for i, p in ipairs(passives) do
				if i > MAX_LIST then break end
				local iv = type(p) == "table" and type(p.level_interval) == "table" and p.level_interval or { }
				local from, to = tonumber(iv[1]), tonumber(iv[2])
				if i == 1 then
					plannerFrom, plannerTo = from, to
				elseif from ~= plannerFrom or to ~= plannerTo then
					plannerFrom, plannerTo = nil, nil
					break
				end
			end
			-- 1-100 is the whole game: no range to keep
			if not (plannerFrom and plannerTo and plannerFrom >= 1 and plannerTo <= 100 and plannerFrom <= plannerTo)
				or (plannerFrom == 1 and plannerTo == 100) then
				plannerFrom, plannerTo = nil, nil
			end
			t_sort(nodeIds)
			level = level or m_min(100, m_max(1, nonAscendancy - 23))
			maxLevel = m_max(maxLevel, level)
			local spec = {
				elem = "Spec",
				attrib = {
					title = title,
					treeVersion = latestTreeVersion,
					classId = ascEntry and tostring(ascEntry.classId) or "0",
					ascendClassId = ascEntry and tostring(ascEntry.ascendClassId) or "0",
					classInternalId = ascEntry and tostring(ascEntry.class.integerId) or nil,
					ascendancyInternalId = ascEntry and (ascEntry.asc.internalId or "") or nil,
					nodes = t_concat(nodeIds, ","),
					masteryEffects = "",
				}
			}
			if hasAttr then
				local overrides = { elem = "Overrides", { elem = "AttributeOverride", attrib = {
					strNodes = t_concat(attrNodes.Strength, ","),
					dexNodes = t_concat(attrNodes.Dexterity, ","),
					intNodes = t_concat(attrNodes.Intelligence, ","),
				} } }
				for _, pick in ipairs(variantPicks) do t_insert(overrides, pick) end
				t_insert(spec, overrides)
			end
			if plannerOrder ~= "" or plannerFrom then
				t_insert(spec, { elem = "BuildPlanner", attrib = {
					from = plannerFrom and tostring(plannerFrom) or nil,
					to = plannerTo and tostring(plannerTo) or nil,
					order = plannerOrder,
				} })
			end
			for ws = 1, 3 do
				if weaponSets[ws] then
					t_insert(spec, { elem = "WeaponSet" .. ws, attrib = { nodes = t_concat(weaponSets[ws], ",") } })
				end
			end
			t_insert(specs, spec)

			-- skills: one socket group per skill, supports after the active gem
			local skillSet = { elem = "SkillSet", attrib = { id = tostring(loadoutIndex), title = title } }
			local skillLines = { }
			for i, s in ipairs(skills) do
				if i > MAX_LIST then break end
				local gameId = type(s) == "table" and str(s.id, 200)
				if gameId then
					local interval = type(s.level_interval) == "table" and s.level_interval or { }
					local from, to = tonumber(interval[1]), tonumber(interval[2])
					local label = (from and to and (from > 1 or to < 100)) and ("Lvl " .. from .. "-" .. to) or ""
					local group = { elem = "Skill", attrib = { enabled = "true", label = label, mainActiveSkill = "1", includeInFullDPS = "false" } }
					local gem, known = gemAttribs(gameId, plainText(s.additional_text), false)
					t_insert(group, gem)
					if not known and not seenMissing["g" .. gameId] then
						seenMissing["g" .. gameId] = true
						t_insert(report.missingGems, gameId)
					end
					local names = { gem.attrib.nameSpec }
					for j, sup in ipairs(type(s.support_skills) == "table" and s.support_skills or { }) do
						if j > 12 then break end
						local supId = type(sup) == "table" and str(sup.id, 200) or str(sup, 200)
						if supId then
							local supGem, supKnown = gemAttribs(supId, type(sup) == "table" and plainText(sup.additional_text) or nil, true)
							t_insert(group, supGem)
							t_insert(names, supGem.attrib.nameSpec)
							if not supKnown and not seenMissing["g" .. supId] then
								seenMissing["g" .. supId] = true
								t_insert(report.missingGems, supId)
							end
						end
					end
					t_insert(skillSet, group)
					t_insert(skillLines, (label ~= "" and ("[" .. label .. "] ") or "") .. t_concat(names, " + "))
				end
			end
			t_insert(skillSets, skillSet)

			-- items: text only, as slot notes
			local itemSet = { elem = "ItemSet", attrib = { id = tostring(loadoutIndex), title = title } }
			local itemLines = { }
			for i, it in ipairs(slots) do
				if i > MAX_LIST then break end
				local inv = type(it) == "table" and str(it.inventory_id, 50)
				local text = type(it) == "table" and plainText(it.additional_text)
				local unique = type(it) == "table" and str(it.unique_name, 100)
				if unique then
					text = "Unique: " .. unique .. ((text and text ~= "") and ("\n" .. text) or "")
				end
				local pobSlot = inv and bySlot[inv .. ":" .. tostring(tonumber(it.slot_x) or 0)]
				if pobSlot and text and text ~= "" then
					local interval = type(it.level_interval) == "table" and it.level_interval or { }
					local from = tonumber(interval[1])
					local note = (from and from > 1) and ("From level " .. from .. ": " .. text) or text
					t_insert(itemSet, { elem = "Slot", attrib = { name = pobSlot, itemId = "0", note = note } })
					t_insert(itemLines, pobSlot .. ": " .. note:gsub("\n", " / "))
				end
			end
			t_insert(itemSets, itemSet)

			t_insert(notes, "== " .. title .. " ==")
			if #skillLines > 0 then t_insert(notes, "Skills:\n" .. t_concat(skillLines, "\n")) end
			if #itemLines > 0 then t_insert(notes, "Items (text from the guide, not real items):\n" .. t_concat(itemLines, "\n")) end
			t_insert(report.loadouts, { title = title, passives = #nodeIds, skills = #skillLines, items = #itemLines })
		end
	end
	if loadoutIndex == 0 then return nil, "the files have no passives, skills or items" end

	local className = ascEntry and ascEntry.class.name or "None"
	local ascendName = ascEntry and ascEntry.asc.name or "None"
	report.className = className
	report.ascendancy = ascendName

	local header = { "Imported from the in-game build planner format." }
	if author then t_insert(header, "Author: " .. author) end
	if link then t_insert(header, "Guide: " .. link) end
	if #report.missingPassives > 0 then t_insert(header, "Passives not found on this tree: " .. t_concat(report.missingPassives, ", ")) end
	if #report.addedPassives > 0 then t_insert(header, "Passives added to link the tree up (the guide left a gap): " .. t_concat(report.addedPassives, ", ")) end
	if #report.unlinkedPassives > 0 then t_insert(header, "Passives not linked to the class start in the guide (Path of Building leaves them out): " .. t_concat(report.unlinkedPassives, ", ")) end
	if #report.missingGems > 0 then t_insert(header, "Gems not known to this PoB version: " .. t_concat(report.missingGems, ", ")) end

	local root = {
		elem = "PathOfBuilding2",
		{ elem = "Build", attrib = {
			level = tostring(maxLevel), className = className, ascendClassName = ascendName,
			targetVersion = liveTargetVersion, mainSocketGroup = "1", viewMode = "TREE",
		} },
		{ elem = "Tree", attrib = { activeSpec = tostring(#specs) }, unpack(specs) },
		{ elem = "Skills", attrib = { activeSkillSet = tostring(#skillSets), sortGemsByDPS = "true" }, unpack(skillSets) },
		{ elem = "Items", attrib = { activeItemSet = tostring(#itemSets) }, unpack(itemSets) },
		{ elem = "Notes", t_concat(header, "\n") .. "\n\n" .. t_concat(notes, "\n\n") },
	}
	local xmlText, err = common.xml.ComposeXML(root)
	if not xmlText then return nil, err end
	return xmlText, report
end

M.PrettyGemName = prettyGemName

return M
