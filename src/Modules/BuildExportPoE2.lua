-- Path of Building
--
-- Module: Build Export (Path of Exile 2 BuildPlanner)
-- Serialises one loadout of the current build into a .build JSON file the
-- in-game BuildPlanner can load.
-- See: https://www.pathofexile.com/developer/docs/game
-- Deathloom fork (Orbhoarder, 12 Dec 2026): closer to the files GGG's planner and guide
-- sites write (no class/ascendancy start nodes, weapon_set only for weapon-set points,
-- slot_y, unique_name, level_interval from "Lvl 1-23" skill labels and "From level N:" slot
-- notes), passives in a stable order, one file per tree when
-- a build has no loadouts, and no crash on gems PoB doesn't know.
-- 13 Dec 2026: matched against a guide site's files (maxroll): charms in Trinket1 slot_x 2-4,
-- a build on an older tree moved to the latest one with its path linked, no weapon default attacks,
-- supports always as { id }, no level range from an item's level requirement.
-- cspell:ignore Deathloom Orbhoarder maxroll

local ipairs = ipairs
local pairs = pairs
local tostring = tostring
local tonumber = tonumber
local t_insert = table.insert
local t_concat = table.concat
local t_sort = table.sort
local s_format = string.format
local m_max = math.max

local dkjson = require "dkjson"

local M = {}

local function safeFilename(name)
	name = (name and name ~= "") and name or "Unnamed"
	name = name:gsub("[\\/:%*%?\"<>|%c]", "-")
	return name
end

local function treeVersionSuffix(treeVersion)
	return treeVersion and " [" .. tostring(treeVersion):gsub("_", ".") .. "]" or ""
end

function M.DefaultDir()
	local home = os.getenv("USERPROFILE") or (GetScriptPath() .. "/../") or ""
	local sep = home:find("\\") and "\\" or "/"
	return home .. sep .. "Documents" .. sep .. "My Games" .. sep
	     .. "Path of Exile 2" .. sep .. "BuildPlanner" .. sep
end

function M.BuildPath(buildName, treeVersion, path)
	local dir = path and (path:match("^(.*[/\\])") or "") or M.DefaultDir()
	return dir .. safeFilename(buildName) .. treeVersionSuffix(treeVersion) .. ".build"
end

function M.DisplayPath(path)
	local defaultDir = M.DefaultDir()
	local sep = defaultDir:find("\\") and "\\" or "/"
	if path:sub(1, #defaultDir):lower() == defaultDir:lower() then
		local fileName = path:sub(#defaultDir + 1)
		return "..." .. sep .. "Path of Exile 2" .. sep .. "BuildPlanner" .. (fileName ~= "" and sep .. fileName or "")
	end
	return "..." .. sep .. (path:gsub("[/\\]+$", ""):match("([^/\\]+)$") or "")
end

--- Insert a loadout name before the extension: "My Build.build" -> "My Build - Leveling.build"
function M.LoadoutPath(basePath, loadoutName, treeVersion)
	local suffix = " - " .. safeFilename(loadoutName)
	local stem, ext = basePath:match("^(.*)(%.[^%./\\]*)$")
	stem, ext = stem or basePath, ext or ""
	local versionSuffix = treeVersion and treeVersionSuffix(treeVersion) or stem:match("( %[%d+%.%d+%])$") or ""
	return stem:gsub(" %[%d+%.%d+%]$", "") .. suffix .. versionSuffix .. ext
end

local function buildAscendancy(spec)
	if not spec or not spec.tree or not spec.curClassId then return nil end
	local class = spec.tree.classes[spec.curClassId]
	if not class or not class.classes or not spec.curAscendClassId then return nil end
	local asc = class.classes[spec.curAscendClassId]
	if not asc or not asc.internalId or asc.internalId == "" then return nil end
	return asc.internalId
end

-- Deathloom fork: "Lvl 1-23", "Level 46-65", "lvl 31+" -> { from, to }
function M.LevelInterval(text)
	if type(text) ~= "string" then return nil end
	-- en and em dashes count as "-"
	text = text:gsub("\226\128[\147\148]", "-")
	local from, to = text:match("[Ll][Ee]?[Vv][Ee]?[Ll]%.?%s*(%d+)%s*%-+%s*(%d+)")
	if not from then
		from = text:match("[Ll][Ee]?[Vv][Ee]?[Ll]%.?%s*(%d+)%s*%+")
		to = from and 100
	end
	from, to = tonumber(from), tonumber(to)
	if not from or not to or from < 1 or to > 100 or from > to then return nil end
	if from == 1 and to == 100 then return nil end
	return { from, to }
end

-- Deathloom fork (13 Dec 2026): a build that PoB holds on an older tree (0.1-0.5) has lost
-- every node that tree lacks or can't link, so its passives on the 1.0 tree came out with gaps.
-- Planner files are for the current game, so such a build goes over to the latest tree: the
-- allocated nodes and the node ids as saved (PassiveSpec.savedNodeIds) by their id (GGG keeps
-- a node's id when it rebalances it, so the path keeps its shape), then short paths of small
-- passives to link them up. Whatever can't be placed or linked, and notables that became
-- another notable, are named in the report, never dropped without a word.
local GAP_MAX = 10
local GAP_FILL_MAX = 60
local function latestClassStart(spec, latest)
	local class = spec.tree and spec.tree.classes and spec.tree.classes[spec.curClassId]
	local classId = class and latest.classNameMap and latest.classNameMap[class.name]
	local latestClass = classId and latest.classes[classId]
	return latestClass and latestClass.startNodeId
end
local function nodeName(node)
	return node and (node.dn or node.name) or "?"
end
local function isStartNode(node)
	return node.type == "ClassStart" or node.type == "AscendClassStart" or node.isAscendancyStart
end
local function isBigNode(node)
	return node.type == "Notable" or node.type == "Keystone" or node.isNotable or node.isKeystone
end
-- Deathloom fork (13 Dec 2026): "Allocation Step #N" order for the planner, as in the guide
-- sites' files. The spec's own order (plannerOrder: from an imported planner file, or the
-- clicks in PoB) when it covers every passive; otherwise a walk out from the class start:
-- each time the nearest notable, keystone or jewel socket with the small passives on the way,
-- then what is left, nearest first. Ascendancy points come in pairs, spread through the steps.
local function isTargetNode(node)
	return isBigNode(node) or node.type == "Socket" or node.isJewelSocket or node.containJewelSocket
end
local function walkOrder(tree, ids, startIds)
	local want, left = {}, 0
	for _, id in ipairs(ids) do want[id] = true; left = left + 1 end
	local reached, out = {}, {}
	for _, id in ipairs(startIds) do reached[id] = true end
	while left > 0 do
		-- breadth-first over the wanted nodes not yet in order
		local parent, queue, head = {}, {}, 1
		for id in pairs(reached) do t_insert(queue, id) end
		t_sort(queue)
		local seen, bestSmall, bestTarget = {}, nil, nil
		for _, id in ipairs(queue) do seen[id] = true end
		while head <= #queue and not bestTarget do
			local id = queue[head]
			head = head + 1
			local node = tree.nodes[id]
			local links = {}
			for _, other in ipairs(node and node.linkedId or {}) do t_insert(links, other) end
			t_sort(links)
			for _, other in ipairs(links) do
				if want[other] and not seen[other] then
					seen[other] = true
					parent[other] = id
					t_insert(queue, other)
					bestSmall = bestSmall or other
					if not bestTarget and isTargetNode(tree.nodes[other]) then bestTarget = other end
				end
			end
		end
		local pick = bestTarget or bestSmall
		if not pick then break end
		local path = {}
		local id = pick
		while id and not reached[id] do
			t_insert(path, 1, id)
			id = parent[id]
		end
		for _, pid in ipairs(path) do
			reached[pid] = true
			want[pid] = nil
			left = left - 1
			t_insert(out, pid)
		end
	end
	-- not linked to the start: by id, at the end
	local rest = {}
	for id in pairs(want) do t_insert(rest, id) end
	t_sort(rest)
	for _, id in ipairs(rest) do t_insert(out, id) end
	return out
end
function M.AllocationOrder(tree, ids, spec)
	local idSet, count = {}, 0
	for _, id in ipairs(ids) do idSet[id] = true; count = count + 1 end
	-- the spec's own order, when it has every passive
	if spec and spec.plannerOrder and #spec.plannerOrder > 0 then
		local out, used = {}, {}
		for _, id in ipairs(spec.plannerOrder) do
			if idSet[id] and not used[id] then used[id] = true; t_insert(out, id) end
		end
		if #out == count then return out end
	end
	local regular, asc, starts, ascStarts = {}, {}, {}, {}
	for _, id in ipairs(ids) do
		local node = tree.nodes[id]
		if node and node.ascendancyName then t_insert(asc, id) else t_insert(regular, id) end
	end
	for id, node in pairs(tree.nodes) do
		if type(id) == "number" and isStartNode(node) then
			if node.ascendancyName then t_insert(ascStarts, id) else t_insert(starts, id) end
		end
	end
	-- only the starts next to the build's own passives
	local function near(list)
		local out = {}
		for _, id in ipairs(list) do
			for _, other in ipairs(tree.nodes[id].linkedId or {}) do
				if idSet[other] then t_insert(out, id); break end
			end
		end
		t_sort(out)
		return out
	end
	t_sort(regular)
	t_sort(asc)
	local regularOrder = walkOrder(tree, regular, near(starts))
	local ascOrder = walkOrder(tree, asc, near(ascStarts))
	local pairsCount = math.ceil(#ascOrder / 2)
	local out, r, a = {}, 1, 1
	for p = 1, pairsCount do
		-- pair p goes after this many regular passives
		local at = math.floor(#regularOrder * p / (pairsCount + 1))
		while r <= at do t_insert(out, regularOrder[r]); r = r + 1 end
		for _ = 1, 2 do
			if ascOrder[a] then t_insert(out, ascOrder[a]); a = a + 1 end
		end
	end
	while r <= #regularOrder do t_insert(out, regularOrder[r]); r = r + 1 end
	return out
end

-- the colours the guide sites give a chosen attribute in "Next node: Attribute (…)"
M.AttributeColours = {
	Strength = "200, 103, 110",
	Dexterity = "134, 189, 163",
	Intelligence = "162, 207, 251",
}
-- and to the option picked on a choice passive (Pathfinder's Brew Concoction)
M.ChoiceColour = "136, 136, 255"
function M.ChosenOption(node, override)
	if not (node and node.isMultipleChoiceVariant and override and override.variantEffectId) then return nil end
	for _, option in ipairs(node.options or {}) do
		if option.effectId == override.variantEffectId then return option.name or option.dn end
	end
	return nil
end
-- the name of the next passive as the guide sites write it: the attribute or option picked in
-- colour, and Jewel as the game's keyword link
function M.StepNodeName(node, override)
	local name = nodeName(node)
	if node and node.isAttribute then
		local colour = override and M.AttributeColours[override.dn]
		if colour then return "Attribute (<rgb(" .. colour .. ")>{Attribute})" end
		return "Attribute"
	end
	local option = M.ChosenOption(node, override)
	if option then return name .. " (<rgb(" .. M.ChoiceColour .. ")>{" .. option .. "})" end
	if name == "Jewel Socket" then return "[Jewel] Socket" end
	return name
end

-- "<b>{<m>{Allocation Step #N}}" and "Next node: …", as the guide sites write it; an author
-- note (Shift+Right-Click in PoB) goes under the step
-- and, on an Attribute or choice passive, which one to pick
function M.StepText(step, note, nextName, attribute, option)
	local text = "<b>{<m>{Allocation Step #" .. step .. "}}"
	if note and note ~= "" then text = text .. "\r\n" .. note end
	if nextName then text = text .. "\r\n<s>{- }<i>{<s>{Next node: " .. nextName .. "}}" end
	local colour = attribute and M.AttributeColours[attribute]
	if colour then
		text = text .. "\r\n\r\n<b>{<m>{Option:}}\r\n<s>{<rgb(" .. colour .. ")>{Attribute} is recommended}"
	elseif option then
		text = text .. "\r\n\r\n<b>{<m>{Option:}}\r\n<s>{<rgb(" .. M.ChoiceColour .. ")>{" .. option .. "} is recommended}"
	end
	return text
end

local function treeName(version)
	local v = treeVersions[version]
	return ((v and v.display) or tostring(version)):gsub("_", ".")
end

local function buildPassives(spec)
	local out, report = {}, nil
	if not spec or not spec.allocNodes then return out, report end
	local notes = spec.nodeNotes or {}
	local onLatest = spec.treeVersion == latestTreeVersion
	local latest = not onLatest and main and main.LoadTree and main:LoadTree(latestTreeVersion)
	local chosen, order = {}, {}
	local function choose(nodeId, idStr, allocMode)
		if chosen[nodeId] then return end
		chosen[nodeId] = { id = idStr, allocMode = allocMode }
		t_insert(order, nodeId)
	end
	if latest then
		report = { fromTree = treeName(spec.treeVersion), toTree = treeName(latestTreeVersion),
			notPlaced = {}, added = {}, unlinked = {}, renamed = {} }
	end
	for nodeId, node in pairs(spec.allocNodes) do
		-- Skip cluster-jewel synthetic subgraph nodes; they aren't in the
		-- vanilla PassiveSkills table the loader looks up.
		-- Deathloom fork: class and ascendancy starts are free, planner files leave them out
		if type(node) == "table" and type(nodeId) == "number" and nodeId < 65536 and not isStartNode(node) then
			if not latest then
				if node.stringId and node.stringId ~= "" then choose(nodeId, node.stringId, node.allocMode) end
			else
				local latestNode = latest.nodes[nodeId]
				if latestNode and latestNode.stringId and latestNode.stringId ~= "" and not isStartNode(latestNode) then
					choose(nodeId, latestNode.stringId, node.allocMode)
					if isBigNode(latestNode) and nodeName(node) ~= nodeName(latestNode) then
						t_insert(report.renamed, s_format("%s (was %s)", nodeName(latestNode), nodeName(node)))
					end
				elseif not latestNode then
					t_insert(report.notPlaced, nodeName(node))
				end
			end
		end
	end
	if latest then
		-- the ids as saved: also the ones the older tree lacks or dropped as unlinked
		for _, nodeId in ipairs(spec.savedNodeIds or {}) do
			local latestNode = type(nodeId) == "number" and nodeId < 65536 and latest.nodes[nodeId]
			local oldNode = spec.tree and spec.tree.nodes and spec.tree.nodes[nodeId]
			if not chosen[nodeId] and latestNode and latestNode.stringId and latestNode.stringId ~= ""
				and not isStartNode(latestNode) and latestNode.type ~= "Mastery" then
				choose(nodeId, latestNode.stringId, oldNode and oldNode.allocMode or 0)
				if oldNode and isBigNode(latestNode) and nodeName(oldNode) ~= nodeName(latestNode) then
					t_insert(report.renamed, s_format("%s (was %s)", nodeName(latestNode), nodeName(oldNode)))
				end
			end
		end
		local startId = latestClassStart(spec, latest)
		local fillGaps = require("Modules.BuildImportPoE2").FillGaps
		local added, unlinked = fillGaps(latest, startId, order, GAP_MAX, GAP_FILL_MAX)
		for _, nodeId in ipairs(added) do
			choose(nodeId, latest.nodes[nodeId].stringId, 0)
			t_insert(report.added, nodeName(latest.nodes[nodeId]))
		end
		for _, nodeId in ipairs(unlinked) do
			t_insert(report.unlinked, nodeName(latest.nodes[nodeId]))
		end
		t_sort(report.notPlaced)
		t_sort(report.added)
		t_sort(report.unlinked)
		t_sort(report.renamed)
		ConPrintf("[PoE2Export] tree %s -> %s: %d passives, %d added to link, %d not on the new tree, %d not linked, %d notables changed",
			tostring(spec.treeVersion), latestTreeVersion, #order, #report.added, #report.notPlaced, #report.unlinked, #report.renamed)
	end
	local tree = latest or spec.tree
	local ids = {}
	for _, nodeId in ipairs(order) do
		if chosen[nodeId].id and chosen[nodeId].id ~= "" then t_insert(ids, nodeId) end
	end
	local stepOrder = (tree and tree.nodes) and M.AllocationOrder(tree, ids, spec) or ids
	for step, nodeId in ipairs(stepOrder) do
		local entry = chosen[nodeId]
		local obj = { id = entry.id }
		-- Deathloom fork: only weapon-set points carry weapon_set (1 or 2)
		if entry.allocMode and entry.allocMode ~= 0 then
			obj.weapon_set = entry.allocMode
		end
		local nextId = stepOrder[step + 1]
		local nextNode = nextId and tree and tree.nodes[nextId]
		local nextName = nextId and M.StepNodeName(nextNode, spec.hashOverrides and spec.hashOverrides[nextId]) or nil
		local thisNode = tree and tree.nodes[nodeId]
		local override = spec.hashOverrides and spec.hashOverrides[nodeId]
		local attribute = thisNode and thisNode.isAttribute and override and override.dn or nil
		obj.additional_text = M.StepText(step, notes[nodeId], nextName, attribute, M.ChosenOption(thisNode, override))
		t_insert(out, obj)
	end
	return out, report
end

local function listNames(names, max)
	if #names <= max then return t_concat(names, ", ") end
	local shown = {}
	for i = 1, max do shown[i] = names[i] end
	return t_concat(shown, ", ") .. s_format(" and %d more", #names - max)
end
-- Deathloom fork: what moving the build to the latest tree did, in plain words, for the
-- planner file's description (the game shows it) and Orbhoarder
function M.TreeReportText(report)
	if not report then return nil end
	local parts = { s_format("Path of Building has this build on the %s passive tree; this file uses the %s tree.", report.fromTree, report.toTree) }
	if #report.added > 0 then
		t_insert(parts, s_format("Added %d passive%s to link the path: %s.", #report.added, #report.added == 1 and "" or "s", listNames(report.added, 12)))
	end
	if #report.notPlaced > 0 then
		t_insert(parts, s_format("Not on the %s tree, left out: %s.", report.toTree, listNames(report.notPlaced, 12)))
	end
	if #report.renamed > 0 then
		t_insert(parts, s_format("Notables that are now different ones: %s.", listNames(report.renamed, 8)))
	end
	if #report.unlinked > 0 then
		t_insert(parts, s_format("Not linked to the rest of the tree (pick a path to them in game): %s.", listNames(report.unlinked, 12)))
	end
	t_insert(parts, s_format("To plan on the %s tree itself, convert the build in Path of Building (tree list, bottom left) and check its path.", report.toTree))
	return t_concat(parts, " ")
end

-- Build the additional_text for a gem instance. An author-set note (via
-- Shift+Right-Click on the gem) takes precedence; otherwise falls back to a
-- "Level N[, Q% Quality]" hint so the loader has something useful to show.
-- The .build schema has no level field on BuildSkill/BuildSupport, so this is
-- the only channel for either piece of info.
--
-- Support gems get the trivial "Level 1, 0% Quality" hint suppressed - that's
-- the default PoB assigns when a support is first placed and showing it on
-- every uncustomised support is just noise. Custom level/quality and notes
-- still come through.
local function gemAdditionalText(gem, isSupport)
	if not gem then return nil end
	if gem.note and gem.note ~= "" then
		return gem.note
	end
	local level = tonumber(gem.level)
	if not level or level <= 0 then return nil end
	local quality = tonumber(gem.quality) or 0
	if isSupport and level == 1 and quality == 0 then
		return nil
	end
	if quality > 0 then
		return "Level " .. tostring(level) .. ", " .. tostring(quality) .. "% Quality"
	end
	return "Level " .. tostring(level)
end

local function activeSkillGems(group)
	local out = {}
	for _, gemInstance in ipairs(group.gemList) do
		if gemInstance.enabled and (gemInstance.gemData or gemInstance.grantedEffect) then
			local grantedEffectList = gemInstance.gemData and gemInstance.gemData.grantedEffectList or { gemInstance.grantedEffect }
			for index, grantedEffect in ipairs(grantedEffectList) do
				if not grantedEffect.support and not grantedEffect.hideFromSideBar
					and (not grantedEffect.hasGlobalEffect or gemInstance["enableGlobal" .. index]) then
					t_insert(out, gemInstance)
				end
			end
		end
	end
	return out
end
-- Deathloom fork: a gem's game id, also for a gem this PoB version doesn't know yet
-- (SkillsTab keeps that id as unknownGameId); the game knows it even if PoB doesn't.
local function rawGemGameId(gem)
	return gem.gemData?.gameId or gem.unknownGameId
end
-- Deathloom fork: a weapon's default attack (SkillGemPlayerDefaultBow and so on) isn't a gem
-- the player sockets, and the guide sites' files never list it
local function isDefaultAttack(gem)
	local id = rawGemGameId(gem)
	return id ~= nil and id:match("/SkillGemPlayerDefault") ~= nil
end
local function gemGameId(gem)
	if isDefaultAttack(gem) then return nil end
	return rawGemGameId(gem)
end
local function isUnknownSupport(gem)
	return not gem.gemData and gem.unknownGameId and gem.unknownGameId:match("/SupportGem") ~= nil
end
local function isUnknownActive(gem)
	return not gem.gemData and gem.unknownGameId and not isUnknownSupport(gem)
end

local function buildSkills(skillSet)
	local out = {}
	if not skillSet or not skillSet.socketGroupList then return out end
	for _, group in ipairs(skillSet.socketGroupList) do
		if group.enabled ~= false and group.gemList and #group.gemList > 0 then
			local activeGem
			-- Deathloom fork: with an active gem PoB doesn't know in the group, PoB's skill
			-- list (and mainActiveSkill) can't see it and may pick another skill, for
			-- example one a support grants. Use the first active gem in the group instead.
			local hasUnknownActive = false
			for _, gem in ipairs(group.gemList) do
				if gem.enabled ~= false and isUnknownActive(gem) then hasUnknownActive = true end
			end
			if hasUnknownActive then
				for _, gem in ipairs(group.gemList) do
					if gem.enabled ~= false and (isUnknownActive(gem) or (gem.gemData and not gem.gemData.grantedEffect?.support)) then
						activeGem = gem
						break
					end
				end
			else
				local activeIdx = tonumber(group.mainActiveSkill) or 1
				if group.displaySkillList then
					local activeSkill = group.displaySkillList[activeIdx]
					activeGem = activeSkill and activeSkill.activeEffect.srcInstance
				else
					-- inactive skill sets don't have a display skill list so we need to make one
					activeGem = activeSkillGems(group)[activeIdx]
				end
				-- Deathloom fork: only a gem the group itself holds as an active gem
				if activeGem then
					local inGroup = false
					for _, gem in ipairs(group.gemList) do
						if gem == activeGem then inGroup = true break end
					end
					if not inGroup or activeGem.gemData?.grantedEffect?.support then
						activeGem = nil
					end
				end
			end
			if not activeGem or isDefaultAttack(activeGem) then continue end
			local activeId = gemGameId(activeGem)
			if activeId then
				local entry = { id = activeId }
				-- Deathloom fork: a "Lvl 1-23" group label is the level range for the skill
				entry.level_interval = M.LevelInterval(group.label)
				local activeText = gemAdditionalText(activeGem, false)
				if activeText then entry.additional_text = activeText end
				local supports = {}
				for _, gem in ipairs(group.gemList) do
					if gem ~= activeGem and gem.enabled ~= false and (gem.gemData?.grantedEffect?.support or isUnknownSupport(gem)) then
						local supId = gemGameId(gem)
						if supId then
							-- Deathloom fork: always an object, as in GGG's and the guide sites' files
							t_insert(supports, { id = supId, additional_text = gemAdditionalText(gem, true) })
						elseif isDefaultAttack(gem) then
							-- a weapon's default attack: left out on purpose
						else
							ConPrintf("[PoE2Export] skipping support gem with no id in group '%s'", tostring(group.label or "?"))
						end
					end
				end
				if #supports > 0 then entry.support_skills = supports end
				t_insert(out, entry)
			else
				ConPrintf("[PoE2Export] skipping active gem with no id in group '%s'", tostring(group.label or "?"))
			end
		end
	end
	return out
end

-- additional_text uses PoE2's Custom Text markup (see
-- https://www.pathofexile.com/developer/docs/game#buildplanner):
--   <bold>{ text }    <italic>{ text }    <red>{ text }    <rgb(R,G,B)>{ text }
-- The format uses { } as delimiters, so any stray braces in mod text must be
-- stripped to avoid breaking the parser.
local function stripBraces(s)
	if not s then return "" end
	return (s:gsub("[{}]", ""))
end

-- Header for non-unique gear. Displays the item's name on two lines, coloured by rarity and shown in a larger text.
-- Usually shows as:
-- Item title
-- Item base name
local function itemHeader(item)
	local rarityCode = colorCodes[item.rarity]
	local colorTag = colorCodeToMarkupColour(rarityCode)
	local itemName = item.name:gsub(", ", "\n")
	return string.format("%s{<b>{%s}}\n", colorTag, itemName)
end

-- Builds a styled hint for non-unique gear. Implicit/rune/enchant mods are
-- italicised to set them apart from explicit mods, matching PoE convention.
function M.ItemAdditionalText(item, withoutHeader)
	-- Deathloom fork: withoutHeader when unique_name already names the item
	local parts = withoutHeader and { } or { itemHeader(item) }
	local function appendPlain(modLines)
		if not modLines then return end
		for _, modLine in ipairs(modLines) do
			local variantCount = modLine.line and modLine.line ~= "" and item:GetModLineVariantCount(modLine) or 0
			if variantCount > 0 then
				local formatted = itemLib.formatModLine(modLine, nil, true)
				if formatted then
					local colorCode = formatted:match("%^x%x%x%x%x%x%x")
					formatted = formatted:gsub("%^x%x%x%x%x%x%x", "")
					local line = string.format("%s{%s}", colorCodeToMarkupColour(colorCode), stripBraces(formatted))
					for _ = 1, variantCount do
						t_insert(parts, line)
					end
				end
			end
		end
	end
	appendPlain(item.enchantModLines)
	appendPlain(item.runeModLines)
	appendPlain(item.implicitModLines)
	appendPlain(item.explicitModLines)
	local text = t_concat(parts, "\n")
	if text == "" then return nil end
	return text
end

-- Deathloom fork: a slot note "From level 45: Keen Greatsword" (what BuildImportPoE2
-- writes for a level_interval) and "Unique: Blood Price" (for unique_name). Returns
-- text (or nil), level_interval (or nil), unique name (or nil).
function M.ParseSlotNote(note)
	if type(note) ~= "string" or note == "" then return nil end
	local interval
	local from, rest = note:match("^[Ff]rom level (%d+):%s*(.*)$")
	if from and tonumber(from) and tonumber(from) > 1 and tonumber(from) <= 100 then
		interval = { tonumber(from), 100 }
		note = rest
	end
	local unique, after = note:match("^Unique:%s*([^\n]+)\n?(.*)$")
	if unique then
		unique = unique:gsub("%s+$", "")
		note = after
	end
	return (note ~= "" and note or nil), interval, unique
end

-- Deathloom fork: charms go in Trinket1 at slot_x 2-4 in the guide sites' files that load in
-- game (maxroll, 13 Dec 2026); GGG's slot table in Data/InventorySlots has them in Flask1
function M.SlotMapping(pobSlotName, mapping)
	local charm = type(pobSlotName) == "string" and tonumber(pobSlotName:match("^Charm (%d)$"))
	if charm then
		return { id = "Trinket1", slot_x = charm + 1, slot_y = 0 }
	end
	return mapping
end

local function buildItems(itemsTab, itemSet, useGeneratedItemText)
	local out = {}
	if not itemsTab or not itemSet then return out end
	for pobSlotName, rawMapping in pairs(data.buildFileInventorySlotMap) do
		local mapping = M.SlotMapping(pobSlotName, rawMapping)
		local slotEntry = itemSet[pobSlotName]
		local item = slotEntry and slotEntry.selItemId and slotEntry.selItemId ~= 0
			and itemsTab.items[slotEntry.selItemId]
		local note = slotEntry and slotEntry.note ~= "" and slotEntry.note
		if note or item and useGeneratedItemText then
			local entry = {
				inventory_id = mapping.id,
				slot_x = mapping.slot_x,
				-- Deathloom fork: GGG's and the guide sites' files always have slot_y
				slot_y = mapping.slot_y or 0,
			}
			if note then
				local text, interval, unique = M.ParseSlotNote(note)
				entry.additional_text = text
				entry.level_interval = interval
				entry.unique_name = unique
			else
				-- Deathloom fork: unique_name lets the planner match the unique by name. No
				-- level_interval from the item's level requirement (13 Dec 2026): the planner
				-- hides an entry outside its range, so boots needing level 80 stayed hidden until 80.
				if item.rarity == "UNIQUE" and item.title and item.title ~= "" then
					entry.unique_name = item.title
				end
				entry.additional_text = M.ItemAdditionalText(item, entry.unique_name ~= nil)
			end

			if entry.additional_text or entry.unique_name or entry.level_interval then
				t_insert(out, entry)
			end
		end
	end
	-- Deathloom fork: stable order (inventory, then slot)
	t_sort(out, function(a, b)
		if a.inventory_id ~= b.inventory_id then return a.inventory_id < b.inventory_id end
		return (a.slot_x or 0) < (b.slot_x or 0)
	end)
	return out
end

--- Resolve a selection into the actual spec/skill set/item set to export.
function M.ResolveSelection(build, selection)
	selection = selection or {}
	local treeTab, skillsTab, itemsTab = build.treeTab, build.skillsTab, build.itemsTab
	local spec = treeTab and (treeTab.specList[selection.specIndex])
	local skillSet = skillsTab and (skillsTab.skillSets[selection.skillSetId])
	local itemSet = itemsTab and (itemsTab.itemSets[selection.itemSetId])
	return spec, skillSet, itemSet
end

function M.GetLoadouts(build)
	local out = {}
	if not (build.treeTab and build.skillsTab and build.itemsTab) then return out end
	build:SyncLoadouts(true)
	for _, displayName in ipairs(build.controls.buildLoadouts.list) do
		-- Deathloom fork: SyncLoadouts leaves "No Loadouts" in the list when there are none
		if not displayName:find("^%^7%^7") and displayName ~= "No Loadouts" then
			local loadout = build:GetLoadoutByName(displayName)
			local plainName = displayName:gsub(" {.-}$", "")
			t_insert(out, {
				name = plainName,
				fileName = displayName,
				specIndex = loadout?.specId,
				skillSetId = loadout?.skillSetId,
				itemSetId = loadout?.itemSetId,
			})
		end
	end
	return out
end

-- Deathloom fork: what to export for a whole build. Its loadouts; with none, one file per
-- passive tree (the guide's stages, "Lvl 1-23" and so on) with the skill set and item set
-- of the same title, else the active ones.
function M.GetExportSelections(build)
	local loadouts = M.GetLoadouts(build)
	if #loadouts > 0 then return loadouts end
	local out = {}
	local treeTab, skillsTab, itemsTab = build.treeTab, build.skillsTab, build.itemsTab
	if not (treeTab and skillsTab and itemsTab) then return out end
	local function byTitle(sets, orderList, title, fallback)
		for _, id in ipairs(orderList or {}) do
			local set = sets[id]
			if set and (set.title or "Default") == title then return id end
		end
		return fallback
	end
	for index, spec in ipairs(treeTab.specList) do
		local title = spec.title or "Default"
		t_insert(out, {
			name = title,
			fileName = title,
			specIndex = index,
			skillSetId = byTitle(skillsTab.skillSets, skillsTab.skillSetOrderList, title, skillsTab.activeSkillSetId),
			itemSetId = byTitle(itemsTab.itemSets, itemsTab.itemSetOrderList, title, itemsTab.activeItemSetId),
		})
	end
	return out
end

-- Deathloom fork (13 Dec 2026): the level range a tree is for (the guide sites give each
-- variant one: Maps 65-100, endgame 95-100): kept from an imported planner file, or "Lvl 65-100"
-- in the tree's title. Every passive gets it; skills and gear that have no range of their own
-- too, and each support the range of its skill, as in the guide sites' files.
function M.StageLevel(spec)
	local level = spec and spec.plannerLevel
	if level and level[1] and level[2] and not (level[1] == 1 and level[2] == 100) then
		return { level[1], level[2] }
	end
	return M.LevelInterval(spec and spec.title)
end
function M.ApplyStageLevel(root, level)
	for _, p in ipairs(root.passives or {}) do
		if level then p.level_interval = { level[1], level[2] } end
	end
	for _, skill in ipairs(root.skills or {}) do
		if level and not skill.level_interval then skill.level_interval = { level[1], level[2] } end
		for _, sup in ipairs(skill.support_skills or {}) do
			if skill.level_interval and not sup.level_interval then
				sup.level_interval = { skill.level_interval[1], skill.level_interval[2] }
			end
		end
	end
	for _, slot in ipairs(root.inventory_slots or {}) do
		if level and not slot.level_interval then slot.level_interval = { level[1], level[2] } end
	end
end

--- Build the in-memory table that will be JSON-encoded as the .build file.
--- Exposed for testing.
function M.BuildTable(build, metadata, selection)
	metadata = metadata or {}
	local spec, skillSet, itemSet = M.ResolveSelection(build, selection)
	local root = {
		name = (metadata.name and metadata.name ~= "") and metadata.name
			or ((build.buildName and build.buildName ~= "") and build.buildName or "Unnamed"),
	}
	local ascendancy = buildAscendancy(spec)
	if ascendancy then root.ascendancy = ascendancy end
	root.author = metadata.author
	root.description = metadata.description

	local treeReport
	root.passives, treeReport = buildPassives(spec)
	local treeText = M.TreeReportText(treeReport)
	if treeText then
		root.description = (root.description and root.description ~= "") and (root.description .. "\n\n" .. treeText) or treeText
	end
	root.skills = buildSkills(skillSet)
	root.inventory_slots = buildItems(build.itemsTab, itemSet, metadata.useGeneratedItemText ~= false)
	M.ApplyStageLevel(root, M.StageLevel(spec))
	return root
end

--- Returns (jsonString, nil) on success, or (nil, errorMessage) on failure.
function M.Export(build, metadata, selection)
	local root = M.BuildTable(build, metadata, selection)
	-- Force array-ness on the three top-level lists even when empty so the
	-- loader sees `[]` instead of `{}`.
	local state = { indent = true, level = 0 }
	local json, err = dkjson.encode(root, state)
	if not json then return nil, "JSON encode failed: " .. tostring(err) end
	return json
end

--- Writes one loadout to disk. Returns (path, nil) on success.
function M.WriteFile(build, path, metadata, selection)
	local json, err = M.Export(build, metadata, selection)
	if not json then return nil, err end
	-- Best-effort: ensure the target directory exists.
	local dir = path:match("^(.*[/\\])")
	if dir then MakeDir(dir) end
	local file = io.open(path, "w")
	if not file then return nil, "Couldn't open the file for writing." end
	file:write(json)
	file:close()
	return path
end

--- Write every loadout to "build - loadout.build"
function M.WriteAllLoadouts(build, basePath, metadata, loadouts)
	local written = {}
	local errors = {}
	loadouts = loadouts or M.GetExportSelections(build)
	if #loadouts == 0 then
		return written, { "This build has no passive trees to export." }
	end
	local pending = {}
	local pathNames = {}
	for _, loadout in ipairs(loadouts) do
		local spec = M.ResolveSelection(build, loadout)
		local path = M.LoadoutPath(basePath, loadout.fileName or loadout.name, spec and spec.treeVersion)
		local pathKey = path:lower()
		if pathNames[pathKey] then
			return written, { s_format("Loadouts '%s' and '%s' export to the same file: %s", pathNames[pathKey], loadout.name, path:match("([^/\\]+)$")) }
		end
		pathNames[pathKey] = loadout.name
		t_insert(pending, { path = path, loadout = loadout })
	end
	for _, entry in ipairs(pending) do
		local path = entry.path
		local loadout = entry.loadout
		local loadoutMeta = {
			name = s_format("%s - %s", metadata and metadata.name or build.buildName, loadout.name),
			author = metadata and metadata.author,
			description = metadata and metadata.description,
			useGeneratedItemText = metadata and metadata.useGeneratedItemText,
		}
		local ok, err = M.WriteFile(build, path, loadoutMeta, loadout)
		if ok then
			t_insert(written, ok)
		else
			t_insert(errors, path:match("([^/\\]+)$") .. ": " .. err)
		end
	end
	return written, errors
end
-- Deathloom fork: every loadout (or tree) as { fileName, text }, for Orbhoarder's
-- "Save as Build Planner files" (ImpactServer buildPlannerExport). Nothing is written.
function M.ExportAll(build, metadata)
	metadata = metadata or {}
	local buildName = (metadata.name and metadata.name ~= "") and metadata.name
		or ((build.buildName and build.buildName ~= "") and build.buildName or "Unnamed")
	local selections = M.GetExportSelections(build)
	local files, seen = {}, {}
	for _, selection in ipairs(selections) do
		local single = #selections == 1
		local name = single and buildName or s_format("%s - %s", buildName, selection.name)
		local json, err = M.Export(build, {
			name = name,
			author = metadata.author,
			description = metadata.description,
		}, selection)
		if not json then return nil, err end
		local fileName = safeFilename(single and buildName or (buildName .. " - " .. (selection.fileName or selection.name)))
		if #fileName > 150 then
			-- cut at a character boundary, not inside a UTF-8 sequence
			local cut = 150
			while cut > 1 and fileName:byte(cut + 1) and fileName:byte(cut + 1) >= 0x80 and fileName:byte(cut + 1) < 0xC0 do
				cut = cut - 1
			end
			fileName = fileName:sub(1, cut)
		end
		local base, n = fileName, 2
		while seen[fileName:lower()] do
			fileName = base .. " (" .. n .. ")"
			n = n + 1
		end
		seen[fileName:lower()] = true
		t_insert(files, { fileName = fileName .. ".build", text = json, loadout = selection.name })
	end
	return files
end

-- Deathloom fork: upstream 0.27.0's .build import (ImportTab's Build Planner import),
-- taken as upstream wrote it; the fork's export above stays the fork's
--- Lists the .build files in a directory as { label, path } entries.
function M.ListBuildFiles(dir)
	local out = {}
	local handle = NewFileSearch(dir .. "*.build")
	while handle do
		local fileName = handle:GetFileName()
		t_insert(out, { label = fileName:gsub("%.build$", ""), path = dir .. fileName })
		if not handle:NextFile() then break end
	end
	t_sort(out, function(a, b) return a.label:lower() < b.label:lower() end)
	return out
end

--- Returns (buildTable, nil) on success, or (nil, errorMessage) on failure.
function M.ReadFile(path)
	local file = io.open(path, "r")
	if not file then return nil, "Couldn't open the file." end
	local text = file:read("*a")
	file:close()
	local buildTable, _, err = dkjson.decode(text)
	if type(buildTable) ~= "table" then
		return nil, "Invalid .build file: " .. tostring(err or "not a JSON object")
	end
	return buildTable
end

local function stripMarkup(text)
	return (text:gsub("\r", ""):gsub("<[^<>{}]*>{", ""):gsub("[{}]", ""))
end

-- Notes recommend an attribute by name, or on some sites (e.g. maxroll) by the attribute's colour.
local attributeColours = { ["200, 103, 110"] = "Strength", ["134, 189, 163"] = "Dexterity", ["162, 207, 251"] = "Intelligence" }
local function recommendedAttribute(text)
	local textLower = text:lower()
	local rgb = text:match("<rgb%(([%d, ]+)%)>")
	return rgb and attributeColours[rgb] or textLower:match("strength") or textLower:match("dexterity") or textLower:match("intelligence")
end

-- Normalises a list of ids or { id = ... } entries. If any entries have level intervals, only the
-- ones still present at the highest level are kept. This is technically not correct, but nobody
-- seems to be using the level interval feature of GGG's format, so it's probably fine.
local function finalEntries(list)
	local entries, levels = {}, {}
	local maxLevel = 0
	for _, entry in ipairs(type(list) == "table" and list or {}) do
		if type(entry) == "string" then
			entry = { id = entry }
		end
		if type(entry) == "table" then
			local interval = entry.level_interval
			local level = type(interval) == "table" and tonumber(interval[2]) or math.huge
			if level < math.huge then
				maxLevel = m_max(maxLevel, level)
			end
			t_insert(entries, entry)
			t_insert(levels, level)
		end
	end
	local out = {}
	for i, entry in ipairs(entries) do
		if levels[i] >= maxLevel then
			t_insert(out, entry)
		end
	end
	return out
end

local function inferClassId(spec, nodeIds)
	local firstFound
	for _, id in ipairs(nodeIds) do
		for _, other in ipairs(spec.nodes[id].linked) do
			for _, className in ipairs(other.type == "ClassStart" and other.classesStart or {}) do
				local classId = spec.tree.classNameMap[className]
				if classId == spec.curClassId then
					return classId
				end
				firstFound = firstFound or classId
			end
		end
	end
	return firstFound or spec.curClassId
end

--- Allocates the passives of a .build table on the given spec. If any passives have level intervals,
--- only the ones still allocated at the highest level are used.
--- Returns the list of unknown passive ids and the number of passives that couldn't be connected.
function M.ImportTree(spec, buildTable)
	local tree = spec.tree
	if not tree.nodeIdByStringId then
		tree.nodeIdByStringId = {}
		for id, node in pairs(tree.nodes) do
			if node.stringId then
				tree.nodeIdByStringId[node.stringId] = id
			end
		end
	end

	local hashList, weaponSets, notes, unknown = {}, {}, {}, {}
	for _, passive in ipairs(finalEntries(buildTable.passives)) do
		local id = tree.nodeIdByStringId[passive.id]
		if not id then
			t_insert(unknown, tostring(passive.id))
		else
			t_insert(hashList, id)
			weaponSets[id] = tonumber(passive.weapon_set) or 0
			notes[id] = type(passive.additional_text) == "string" and passive.additional_text or nil
		end
	end

	local ascendancy = type(buildTable.ascendancy) == "string" and tree.internalAscendNameMap[buildTable.ascendancy] or nil
	local classId = ascendancy and ascendancy.classId or inferClassId(spec, hashList)
	spec:ImportFromNodeList(nil, classId, ascendancy and ascendancy.ascendClassId or 0, 0, hashList, weaponSets, {}, {})

	for id, note in pairs(notes) do
		local attribute = recommendedAttribute(note)
		local attributeIndex = attribute and spec:GetAttributeIndexForNodeId(id, attribute) or 0
		if attributeIndex > 0 then
			spec:SwitchAttributeNode(id, attributeIndex)
		end
		-- Avoid putting our own allocation hint in the note
		if note ~= "Allocate " .. tostring(attribute) then
			spec.nodeNotes[id] = stripMarkup(note)
		end
	end
	local disconnected = 0
	for id in pairs(weaponSets) do
		if not spec.allocNodes[id] then
			disconnected = disconnected + 1
		elseif spec.nodes[id].isAttribute and not spec.hashOverrides[id] then
			spec:SwitchAttributeNode(id, spec.attributeIndex or 1)
		end
		if spec.hashOverrides[id] then
			spec:ReplaceNode(spec.nodes[id], spec.hashOverrides[id])
		end
	end
	return unknown, disconnected, ascendancy ~= nil
end

local function importGem(skillsTab, entry)
	local variants = data.gemsByGameId[entry.id]
	local gemData = variants and variants[next(variants)]
	if not gemData then return end
	return {
		gemId = gemData.id,
		nameSpec = gemData.name,
		skillId = gemData.grantedEffectId,
		level = skillsTab:ProcessGemLevel(gemData),
		quality = skillsTab.defaultGemQuality or 0,
		corrupted = skillsTab.defaultCorruptionState == true,
		corruptLevel = skillsTab.defaultCorruptionLevel,
		count = 1,
		enabled = true,
		enableGlobal1 = true,
		enableGlobal2 = true,
	}
end

--- Adds the skills of a .build table to the given skill set as socket groups. Supports are
--- added to the group of the skill they're listed under. Returns the list of unknown gem ids.
function M.ImportSkills(skillsTab, skillSet, buildTable)
	local unknown = {}
	for _, skill in ipairs(finalEntries(buildTable.skills)) do
		local active = importGem(skillsTab, skill)
		if active then
			local group = { label = "", enabled = true, mainActiveSkill = 1, gemList = { active } }
			for _, support in ipairs(finalEntries(skill.support_skills)) do
				local gem = importGem(skillsTab, support)
				if gem then
					t_insert(group.gemList, gem)
				else
					t_insert(unknown, tostring(support.id))
				end
			end
			skillsTab:ProcessSocketGroup(group)
			t_insert(skillSet.socketGroupList, group)
		else
			t_insert(unknown, tostring(skill.id))
		end
	end
	return unknown
end

return M
