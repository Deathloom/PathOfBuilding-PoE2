-- Deathloom fork (13 Dec 2026): the guide site's own .build files for one build (four
-- variants, from maxroll) load in game. Import each, export it again, and check that the
-- export keeps what the game reads: passives, charms in Trinket1, supports, uniques.
-- cspell:ignore maxroll Voltaxic Deathloom buildplanner
local BuildImportPoE2 = require("Modules.BuildImportPoE2")
local BuildExportPoE2 = require("Modules.BuildExportPoE2")
local dkjson = require "dkjson"
local t_insert = table.insert

local VARIANTS = { "Campaign", "Maps", "HybridVoltaxic", "HybridPhys" }

local function readFixture(name)
	local f = assert(io.open("../spec/fixtures/buildplanner/" .. name .. ".build", "rb"))
	local text = f:read("*a")
	f:close()
	return text
end

local function idSet(list, key)
	local out = { }
	for _, entry in ipairs(list or { }) do
		out[key and entry[key] or entry] = true
	end
	return out
end

local function count(set)
	local n = 0
	for _ in pairs(set) do n = n + 1 end
	return n
end

describe("PoE2 BuildPlanner export against a guide's files", function()
	local guides, exported

	setup(function()
		guides, exported = { }, { }
		local files = { }
		for _, name in ipairs(VARIANTS) do
			guides[name] = dkjson.decode(readFixture(name))
			table.insert(files, { name = name .. ".build", build = BuildImportPoE2.Parse(readFixture(name)) })
		end
		local xml = BuildImportPoE2.ToXml(files)
		newBuild()
		loadBuildFromXML(xml, "Guide fixtures")
		local out = BuildExportPoE2.ExportAll(build, { })
		assert.are.equal(#VARIANTS, #out)
		for i, name in ipairs(VARIANTS) do
			exported[name] = dkjson.decode(out[i].text)
		end
	end)

	it("exports the same passives as the guide, ascendancy nodes included", function()
		for _, name in ipairs(VARIANTS) do
			local want = idSet(guides[name].passives, "id")
			local got = idSet(exported[name].passives, "id")
			assert.is_true(count(want) > 100, name)
			assert.are.same(want, got, name)
		end
	end)

	it("puts charms in Trinket1 at slot_x 2 to 4 and flasks in Flask1", function()
		for _, name in ipairs(VARIANTS) do
			local guideCharms, gotCharms = 0, 0
			for _, entry in ipairs(guides[name].inventory_slots) do
				if entry.inventory_id == "Trinket1" and entry.slot_x >= 2 then guideCharms = guideCharms + 1 end
			end
			for _, entry in ipairs(exported[name].inventory_slots) do
				if entry.inventory_id == "Trinket1" and entry.slot_x >= 2 then
					gotCharms = gotCharms + 1
					assert.is_true(entry.slot_x <= 4, name)
				end
				if entry.inventory_id == "Flask1" then
					assert.is_true(entry.slot_x <= 1, name .. " has a charm in Flask1")
				end
			end
			assert.is_true(guideCharms > 0, name)
			assert.are.equal(guideCharms, gotCharms, name)
		end
	end)

	it("keeps every slot and unique name from the guide", function()
		for _, name in ipairs(VARIANTS) do
			local function slots(list)
				local out = { }
				for _, entry in ipairs(list) do
					out[entry.inventory_id .. ":" .. (entry.slot_x or 0)] = entry.unique_name or true
				end
				return out
			end
			assert.are.same(slots(guides[name].inventory_slots), slots(exported[name].inventory_slots), name)
		end
	end)

	it("exports the guide's skills, supports as objects, and no weapon default attack", function()
		for _, name in ipairs(VARIANTS) do
			assert.are.same(idSet(guides[name].skills, "id"), idSet(exported[name].skills, "id"), name)
			for _, skill in ipairs(exported[name].skills) do
				assert.is_nil(skill.id:match("SkillGemPlayerDefault"), name)
				for _, support in ipairs(skill.support_skills or { }) do
					assert.are.equal("table", type(support), name .. " " .. skill.id)
					assert.is_string(support.id)
				end
			end
		end
	end)

	it("still exports a skill that has no supports", function()
		local found
		for _, skill in ipairs(exported.Campaign.skills) do
			if skill.id:match("HeraldOfPlague") then found = skill end
		end
		assert.is_not_nil(found)
	end)

	it("adds no level range taken from an item's level requirement", function()
		for _, name in ipairs(VARIANTS) do
			for _, entry in ipairs(exported[name].inventory_slots) do
				if entry.level_interval then
					assert.are.equal(100, entry.level_interval[2], name)
					assert.are_not.equal(80, entry.level_interval[1], name .. " " .. entry.inventory_id)
				end
			end
		end
	end)

	-- the guide's 1.0 nodes in a spec saved on an older tree: PoB drops what that tree lacks or
	-- can't link, as with a build made before 1.0
	local function loadOnTree(version, dropSaved)
		local xml = BuildImportPoE2.ToXml({ { name = "Campaign.build", build = BuildImportPoE2.Parse(readFixture("Campaign")) } })
		newBuild()
		loadBuildFromXML((xml:gsub('treeVersion="' .. latestTreeVersion .. '"', 'treeVersion="' .. version .. '"')), "Old tree")
		local spec = build.treeTab.specList[1]
		assert.are.equal(version, spec.treeVersion)
		if dropSaved then spec.savedNodeIds = nil end
		return dkjson.decode(BuildExportPoE2.ExportAll(build, { })[1].text)
	end

	local function unlinkedCount(passives)
		local tree = main:LoadTree(latestTreeVersion)
		local byStringId, startId = { }, nil
		for id, node in pairs(tree.nodes) do
			if node.stringId and node.stringId ~= "" then byStringId[node.stringId] = id end
		end
		for _, class in pairs(tree.classes) do
			if class.name == "Ranger" then startId = class.startNodeId end
		end
		local have = { }
		for _, p in ipairs(passives) do have[byStringId[p.id]] = true end
		local reached, stack = { [startId] = true }, { startId }
		while #stack > 0 do
			local id = table.remove(stack)
			for _, other in ipairs(tree.nodes[id].linkedId or { }) do
				if have[other] and not reached[other] then
					reached[other] = true
					t_insert(stack, other)
				end
			end
		end
		local n = 0
		for id in pairs(have) do
			if not reached[id] and not tree.nodes[id].ascendancyName then n = n + 1 end
		end
		return n
	end

	it("moves a build on an older tree to the latest tree with the whole path", function()
		for _, version in ipairs({ "0_1", "0_3", "0_5" }) do
			local out = loadOnTree(version)
			assert.are.same(idSet(guides.Campaign.passives, "id"), idSet(out.passives, "id"), version)
			assert.are.equal(0, unlinkedCount(out.passives), version)
			assert.truthy(out.description:find("this build on the " .. version:gsub("_", ".") .. " passive tree", 1, true), version)
			-- a notable that is another one on the latest tree is named
			assert.truthy(out.description:find("Honed Blade (was Sharp Sight)", 1, true), version)
		end
	end)

	it("links the path up when the build file only has what the older tree kept", function()
		for _, version in ipairs({ "0_1", "0_3" }) do
			local out = loadOnTree(version, true)
			assert.is_true(#out.passives > 50, version)
			assert.are.equal(0, unlinkedCount(out.passives), version)
			assert.truthy(out.description:find("to link the path", 1, true), version)
		end
	end)

	it("adds no tree note for a build on the latest tree", function()
		assert.is_nil(exported.Campaign.description)
	end)
	-- Deathloom fork (13 Dec 2026): what the guide's files hold beyond the passives themselves.
	-- Other tests load other builds, so these load the guide's files again.
	local function guideSpecs()
		local files = { }
		for _, name in ipairs(VARIANTS) do
			t_insert(files, { name = name .. ".build", build = BuildImportPoE2.Parse(readFixture(name)) })
		end
		newBuild()
		loadBuildFromXML(BuildImportPoE2.ToXml(files), "Guide fixtures")
		local specs = { }
		for i, name in ipairs(VARIANTS) do specs[name] = build.treeTab.specList[i] end
		return specs
	end
	it("keeps the guide's allocation steps, picks and level range, passive for passive", function()
		for _, name in ipairs(VARIANTS) do
			local want, got = guides[name].passives, exported[name].passives
			assert.are.equal(#want, #got, name)
			for i, p in ipairs(want) do
				assert.are.equal(p.id, got[i].id, name .. " step " .. i)
				assert.are.equal(p.additional_text, got[i].additional_text, name .. " step " .. i)
				-- 1-100 is the whole game: left out, as before
				local range = p.level_interval
				if range and range[1] == 1 and range[2] == 100 then range = nil end
				assert.are.same(range, got[i].level_interval, name .. " step " .. i)
			end
		end
	end)

	it("gives skills, supports and gear the stage's level range", function()
		for _, name in ipairs(VARIANTS) do
			for i, skill in ipairs(guides[name].skills) do
				local got = exported[name].skills[i]
				assert.are.same(skill.level_interval, got.level_interval, name .. " " .. skill.id)
				for j, sup in ipairs(skill.support_skills or { }) do
					assert.are.same(sup.level_interval, got.support_skills[j].level_interval, name .. " " .. sup.id)
				end
			end
		end
		for _, entry in ipairs(exported.Maps.inventory_slots) do
			assert.are.same({ 65, 100 }, entry.level_interval, entry.inventory_id)
		end
	end)

	it("sets the attributes and Brew Concoction the guide picks", function()
		local spec = guideSpecs().Maps
		local dex, acidic = 0, false
		for nodeId, override in pairs(spec.hashOverrides) do
			if spec.tree.nodes[nodeId].isAttribute and override.dn == "Dexterity" then dex = dex + 1 end
			if BuildExportPoE2.ChosenOption(spec.tree.nodes[nodeId], override) == "Acidic Concoction" then acidic = true end
		end
		assert.is_true(dex > 10)
		assert.is_true(acidic)
	end)

	it("orders a tree with no saved order out from the class start", function()
		local spec = guideSpecs().HybridVoltaxic
		local ids = { }
		for nodeId, node in pairs(spec.allocNodes) do
			if nodeId < 65536 and node.stringId and node.stringId ~= "" and node.type ~= "ClassStart"
				and node.type ~= "AscendClassStart" and not node.isAscendancyStart then
				t_insert(ids, nodeId)
			end
		end
		local order = BuildExportPoE2.AllocationOrder(spec.tree, ids, nil)
		assert.are.equal(#ids, #order)
		-- every step links to an earlier step or a start, so the path is never broken
		local placed, ascSteps, asc = { }, { }, 0
		for _, id in ipairs(order) do
			local node = spec.tree.nodes[id]
			local linked = false
			for _, other in ipairs(node.linkedId) do
				local o = spec.tree.nodes[other]
				if placed[other] or o.type == "ClassStart" or o.isAscendancyStart then linked = true end
			end
			assert.is_true(linked, node.dn or tostring(id))
			placed[id] = true
			if node.ascendancyName then asc = asc + 1; t_insert(ascSteps, asc) end
		end
		assert.is_true(asc >= 6)
		-- ascendancy points come two at a time, not all at the start or the end
		assert.are_not.equal(order[1], order[1] and spec.tree.nodes[order[1]].ascendancyName and order[1])
		assert.is_nil(spec.tree.nodes[order[#order]].ascendancyName)
	end)

	it("records the order nodes are allocated in PoB and saves it with the tree", function()
		local spec = guideSpecs().Campaign
		local saved = copyTable(spec.plannerOrder)
		spec.plannerOrder = { }
		local a, b, c = saved[1], saved[2], saved[3]
		-- a path is target first; the order is root first, and allocating again moves it last
		spec:RecordPlannerOrder({ spec.nodes[b], spec.nodes[a] })
		spec:RecordPlannerOrder({ spec.nodes[c] })
		spec:RecordPlannerOrder({ spec.nodes[a] })
		assert.are.same({ b, c, a }, spec.plannerOrder)
		spec.plannerOrder = saved
		local xml = { elem = "Spec", attrib = { } }
		spec:Save(xml)
		local planner
		for _, child in ipairs(xml) do
			if type(child) == "table" and child.elem == "BuildPlanner" then planner = child end
		end
		assert.is_truthy(planner)
		assert.are.equal(table.concat(saved, ","), planner.attrib.order)
		assert.is_nil(planner.attrib.from) -- Campaign is the whole game
	end)

	it("reads a stage's level range from the tree's title", function()
		assert.are.same({ 65, 100 }, BuildExportPoE2.StageLevel({ title = "Maps (Lvl 65-100)" }))
		assert.are.same({ 75, 100 }, BuildExportPoE2.StageLevel({ title = "Voltaxic", plannerLevel = { 75, 100 } }))
		assert.is_nil(BuildExportPoE2.StageLevel({ title = "Campaign", plannerLevel = { 1, 100 } }))
	end)
end)
