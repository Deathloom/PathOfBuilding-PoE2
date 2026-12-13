-- Deathloom fork (13 Dec 2026): the guide site's own .build files for one build (four
-- variants, from maxroll) load in game. Import each, export it again, and check that the
-- export keeps what the game reads: passives, charms in Trinket1, supports, uniques.
-- cspell:ignore maxroll Voltaxic Deathloom buildplanner
local BuildImportPoE2 = require("Modules.BuildImportPoE2")
local BuildExportPoE2 = require("Modules.BuildExportPoE2")
local dkjson = require "dkjson"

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

	it("finds passives for a build on a tree with no string ids", function()
		local spec = build.treeTab.specList[1]
		local stripped, total = { }, 0
		for nodeId, node in pairs(spec.allocNodes) do
			stripped[nodeId] = setmetatable({ stringId = false }, { __index = node })
			total = total + 1
		end
		local original = spec.allocNodes
		spec.allocNodes = stripped
		local ok, out = pcall(BuildExportPoE2.BuildTable, build, { }, { specIndex = 1, skillSetId = build.skillsTab.activeSkillSetId })
		spec.allocNodes = original
		assert.is_true(ok, tostring(out))
		assert.are.same(idSet(guides.Campaign.passives, "id"), idSet(out.passives, "id"))
	end)

	it("takes no string id from the latest tree when the node there has another name", function()
		local tree = main:LoadTree(latestTreeVersion)
		for nodeId, node in pairs(tree.nodes) do
			if node.stringId and node.dn then
				assert.are.equal(node.stringId, BuildExportPoE2.LatestStringId(nodeId, { dn = node.dn }))
				assert.is_nil(BuildExportPoE2.LatestStringId(nodeId, { dn = node.dn .. " (old)" }))
				return
			end
		end
		error("no node with a string id in the latest tree")
	end)
end)
