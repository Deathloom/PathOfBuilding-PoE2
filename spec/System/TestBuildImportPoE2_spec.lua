-- cspell:ignore Deathloom ASCPATH Shockburst
-- Deathloom fork: in-game BuildPlanner (.build) import, the reverse of BuildExportPoE2
local BuildImportPoE2 = require("Modules.BuildImportPoE2")
local BuildExportPoE2 = require("Modules.BuildExportPoE2")

describe("PoE2 BuildPlanner import", function()
	before_each(function()
		newBuild()
	end)

	-- a connected path from the Duelist start, as stringIds (real builds are connected;
	-- PoB drops nodes that don't link to the class start)
	local function duelistPath(count, ascendancy)
		local tree = main:LoadTree(latestTreeVersion)
		local startId
		for _, class in pairs(tree.classes) do
			if class.name == "Duelist" then startId = class.startNodeId end
		end
		if ascendancy then
			for id, node in pairs(tree.nodes) do
				if node.isAscendancyStart and node.ascendancyName == ascendancy then startId = id end
			end
		end
		local ids, seen, queue = { }, { [startId] = true }, { tree.nodes[startId] }
		while #queue > 0 and #ids < count do
			local node = table.remove(queue, 1)
			for _, otherId in ipairs(node.linkedId) do
				local other = tree.nodes[otherId]
				if other and not seen[other.id] and other.ascendancyName == ascendancy and not other.isMultipleChoiceOption and other.type ~= "ClassStart" and other.stringId and other.stringId ~= "" then
					seen[other.id] = true
					table.insert(ids, other.stringId)
					table.insert(queue, other)
				end
			end
		end
		return ids
	end

	local function withPath(json)
		local list = { }
		for _, id in ipairs(duelistPath(6)) do table.insert(list, '{"id":"' .. id .. '"}') end
		local asc = { }
		for _, id in ipairs(duelistPath(2, "Master at Arms")) do table.insert(asc, '{"id":"' .. id .. '"}') end
		return (json:gsub("ASCPATH", table.concat(asc, ",")):gsub("PATH", table.concat(list, ",")))
	end

	local endgame = [[{
		"author": "Tester",
		"link": "https://example.com/guide",
		"ascendancy": "master-at-arms",
		"name": "Endgame - Test Cyclone",
		"passives": [ PATH, ASCPATH, {"id":"not_a_real_node"} ],
		"skills": [
			{ "id":"Metadata/Items/Gems/SkillGemLeapSlam", "level_interval":[1,100],
			  "support_skills":[ {"id":"Metadata/Items/Gems/SupportGemRageThree"}, "Metadata/Items/Gem/SupportGemBurgeonTwo" ] },
			{ "id":"Metadata/Items/Gem/SkillGemTrinity", "level_interval":[58,100], "additional_text":"<bold>{Level 18}" }
		],
		"inventory_slots": [
			{ "inventory_id":"Weapon1", "slot_x":0, "level_interval":[45,100], "additional_text":"Keen Greatsword\n1. 40% increased Physical Damage" },
			{ "inventory_id":"Flask1", "slot_x":2, "additional_text":"Any Charm" },
			{ "inventory_id":"Ring1", "slot_x":0, "unique_name":"The Taming" }
		]
	}]]
	local levelling = [[{ "name":"Lvl 1-23 - Test Cyclone", "passives":[PATH],
		"skills":[{"id":"Metadata/Items/Gem/SkillGemNotInThisVersion","level_interval":[1,23]}], "inventory_slots":[] }]]

	it("names gems this version doesn't know", function()
		assert.are.equal("Frost Bomb", BuildImportPoE2.PrettyGemName("Metadata/Items/Gem/SkillGemFrostBomb"))
		assert.are.equal("Rage III", BuildImportPoE2.PrettyGemName("Metadata/Items/Gems/SupportGemRageThree"))
		assert.are.equal("Focused Curse", BuildImportPoE2.PrettyGemName("Metadata/Items/Gems/SkillGemFocusedCurseSupport"))
	end)

	it("refuses files that are not build planner JSON", function()
		assert.is_nil(BuildImportPoE2.Parse("<xml/>"))
		assert.is_nil(BuildImportPoE2.Parse("{\"foo\":1}"))
		assert.is_nil(BuildImportPoE2.Parse(""))
		assert.is_table(BuildImportPoE2.Parse(withPath(endgame)))
	end)

	it("turns each file into a loadout PoB loads", function()
		local files = {
			{ name = "Lvl 1-23 - Test Cyclone.build", build = BuildImportPoE2.Parse(withPath(levelling)) },
			{ name = "Endgame - Test Cyclone.build", build = BuildImportPoE2.Parse(withPath(endgame)) },
			{ name = "Empty.build", build = BuildImportPoE2.Parse("{\"passives\":[],\"skills\":[]}") },
		}
		local xmlText, report = BuildImportPoE2.ToXml(files)
		assert.is_string(xmlText)
		assert.are.equal(2, #report.loadouts)
		assert.are.equal("Duelist", report.className)
		assert.are.equal("Master at Arms", report.ascendancy)
		assert.are.same({ "not_a_real_node" }, report.missingPassives)
		assert.are.same({ "Metadata/Items/Gem/SkillGemNotInThisVersion" }, report.missingGems)
		assert.are.equal("Level 23: Lvl 1-23 - Test Cyclone", report.loadouts[1].title)

		loadBuildFromXML(xmlText, "import test")
		assert.are.equal(2, #build.treeTab.specList)
		local spec = build.spec
		assert.are.equal("Endgame - Test Cyclone", spec.title)
		assert.are.equal("Duelist", spec.curClassName)
		assert.are.equal("Master at Arms", spec.curAscendClassName)
		local want = duelistPath(6)
		for _, id in ipairs(duelistPath(2, "Master at Arms")) do table.insert(want, id) end
		for _, id in ipairs(want) do
			local found = false
			for _, node in pairs(spec.allocNodes) do
				if node.stringId == id then found = true end
			end
			assert.is_true(found, id .. " allocated")
		end

		local groups = build.skillsTab.socketGroupList
		assert.are.equal(2, #groups)
		assert.are.equal("Leap Slam", groups[1].gemList[1].nameSpec)
		assert.are.equal(3, #groups[1].gemList)
		assert.are.equal(18, groups[2].gemList[1].level)
		assert.are.equal("Lvl 58-100", groups[2].label)

		local slot = build.itemsTab.activeItemSet["Weapon 1"]
		assert.truthy(slot.note:find("Keen Greatsword", 1, true))
		assert.truthy(slot.note:find("From level 45", 1, true))
		assert.truthy(build.itemsTab.activeItemSet["Charm 1"].note == "Any Charm")
		assert.are.equal("Unique: The Taming", build.itemsTab.activeItemSet["Ring 1"].note)
		assert.truthy(build.notesTab.controls.edit.buf:find("example.com/guide", 1, true))
	end)

	it("round-trips passives through BuildExportPoE2", function()
		local xmlText = BuildImportPoE2.ToXml({ { name = "x.build", build = BuildImportPoE2.Parse(withPath(endgame)) } })
		loadBuildFromXML(xmlText, "round trip")
		local exported = BuildExportPoE2.BuildTable(build, {}, {
			specIndex = build.treeTab.activeSpec,
			skillSetId = build.skillsTab.activeSkillSetId,
			itemSetId = build.itemsTab.activeItemSetId,
		})
		local ids = { }
		for _, p in ipairs(exported.passives) do ids[p.id] = true end
		for _, id in ipairs(duelistPath(6)) do
			assert.is_true(ids[id], id)
		end
		assert.are.equal("Duelist1", exported.ascendancy)
	end)
	it("exports one planner file per imported loadout, matching the imported files", function()
		local shroud = [[{ "name":"Lvl 23-46 - Test Cyclone", "passives":[PATH],
			"skills":[{"id":"Metadata/Items/Gems/SkillGemShroud","level_interval":[23,46]},
				{"id":"Metadata/Items/Gems/SkillGemEngage","level_interval":[23,46]}], "inventory_slots":[] }]]
		local xmlText = BuildImportPoE2.ToXml({
			{ name = "Lvl 1-23 - Test Cyclone.build", build = BuildImportPoE2.Parse(withPath(levelling)) },
			{ name = "Lvl 23-46 - Test Cyclone.build", build = BuildImportPoE2.Parse(withPath(shroud)) },
			{ name = "Endgame - Test Cyclone.build", build = BuildImportPoE2.Parse(withPath(endgame)) },
		})
		loadBuildFromXML(xmlText, "export test")
		-- an unknown gem keeps its game id and is not loosely matched to another gem
		local unknown = 0
		for _, skillSet in pairs(build.skillsTab.skillSets) do
			for _, group in ipairs(skillSet.socketGroupList) do
				for _, gem in ipairs(group.gemList) do
					if gem.unknownGameId then
						unknown = unknown + 1
						assert.is_nil(gem.gemData, gem.nameSpec)
					end
				end
			end
		end
		assert.is_true(unknown >= 1)
		-- and saving keeps that id
		assert.truthy(build:SaveDB("export test"):find("SkillGemNotInThisVersion", 1, true))

		local files = BuildExportPoE2.ExportAll(build, { name = "Test Cyclone", author = "Tester" })
		assert.are.equal(3, #files)
		local byName = { }
		for _, file in ipairs(files) do
			assert.truthy(file.fileName:match("%.build$"))
			byName[file.fileName] = BuildImportPoE2.Parse(file.text)
			assert.is_table(byName[file.fileName], file.fileName)
		end
		-- gems PoB doesn't know are exported by their game id, never as another skill
		local exportedIds = { }
		for name, root in pairs(byName) do
			for _, skill in ipairs(root.skills) do
				exportedIds[skill.id] = true
				assert.is_nil(skill.id:find("ShockburstRounds", 1, true), name)
				assert.is_nil(skill.id:find("Disengage", 1, true), name)
			end
		end
		assert.is_true(exportedIds["Metadata/Items/Gem/SkillGemNotInThisVersion"])

		local out
		for name, root in pairs(byName) do
			if name:find("Endgame", 1, true) then out = root end
		end
		assert.is_table(out)
		assert.are.equal("Duelist1", out.ascendancy)
		local tree = main:LoadTree(latestTreeVersion)
		local ids = { }
		for _, passive in ipairs(out.passives) do
			ids[passive.id] = true
			assert.is_nil(passive.weapon_set)
		end
		for _, node in pairs(tree.nodes) do
			if node.isAscendancyStart or node.type == "ClassStart" or node.type == "AscendClassStart" then
				assert.is_nil(ids[node.stringId or ""], "start node " .. tostring(node.stringId))
			end
		end
		for _, id in ipairs(duelistPath(6)) do assert.is_true(ids[id], id) end

		local leap
		for _, skill in ipairs(out.skills) do
			if skill.id == "Metadata/Items/Gems/SkillGemLeapSlam" then leap = skill end
		end
		assert.is_table(leap)
		assert.is_nil(leap.level_interval)
		local supports = { }
		for _, sup in ipairs(leap.support_skills or { }) do supports[type(sup) == "table" and sup.id or sup] = true end
		assert.is_true(supports["Metadata/Items/Gems/SupportGemRageThree"])

		local slots = { }
		for _, slot in ipairs(out.inventory_slots) do
			assert.is_number(slot.slot_y)
			slots[slot.inventory_id .. ":" .. slot.slot_x] = slot
		end
		assert.are.equal("The Taming", slots["Ring1:0"].unique_name)
		assert.are.same({ 45, 100 }, slots["Weapon1:0"].level_interval)
		assert.truthy(slots["Weapon1:0"].additional_text:find("Keen Greatsword", 1, true))
		-- 13 Dec 2026: charms go to Trinket1 at slot_x 2-4, as in maxroll's files that load in game
		assert.are.equal("Any Charm", slots["Trinket1:2"].additional_text)
		assert.is_nil(slots["Flask1:2"])
	end)

	it("reads level ranges from labels and slot notes", function()
		assert.are.same({ 1, 23 }, BuildExportPoE2.LevelInterval("Lvl 1-23"))
		assert.are.same({ 46, 65 }, BuildExportPoE2.LevelInterval("Level 46 - 65 mapping"))
		assert.are.same({ 58, 100 }, BuildExportPoE2.LevelInterval("Lvl 58+"))
		assert.is_nil(BuildExportPoE2.LevelInterval("Lvl 1-100"))
		assert.is_nil(BuildExportPoE2.LevelInterval("Lvl 30-10"))
		assert.is_nil(BuildExportPoE2.LevelInterval("Main skill"))
		assert.are.same({ 1, 23 }, BuildExportPoE2.LevelInterval("Lvl 1\226\128\14823"))
		assert.are.same({ 1, 23 }, BuildExportPoE2.LevelInterval("Lvl 1 \226\128\148 23"))
		local text, interval, unique = BuildExportPoE2.ParseSlotNote("From level 45: Keen Greatsword")
		assert.are.equal("Keen Greatsword", text)
		assert.are.same({ 45, 100 }, interval)
		assert.is_nil(unique)
		text, interval, unique = BuildExportPoE2.ParseSlotNote("Unique: The Taming")
		assert.are.equal("The Taming", unique)
	end)
end)
