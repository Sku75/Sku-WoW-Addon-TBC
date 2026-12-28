---------------------------------------------------------------------------------------------------------------------------------------
-- SkuQuest Proximity.lua  [43.2]
-- Entfernungsaufloesung fuer Quests: "wie weit ist das, worum es bei dieser
-- Quest gerade geht" -- das offene Questziel, oder bei einer fertigen Quest der
-- Abgabe-NPC.
--
-- Idee aus ZenqFRs Begleit-Addon SkuQuestNearby uebernommen, Mechanik nativ
-- nachgebaut (kein Questie, kein GatherMate2, kein zweites Addon).
--
-- Die Datei ist reine Rechnung, ohne Menue und ohne Zustand: sie liest SkuDB
-- und SkuNav.Geo und gibt Zahlen zurueck. Das Menue dazu baut SkuQuest/Options.
--
-- ZWEI STUFEN, und die Reihenfolge ist der Punkt:
--   1. ZONE      -- der naechste aufgezeichnete Spawnpunkt IN DER ZONE, in der
--      der Spieler steht. Die Auswahl laeuft billig in Kartenkoordinaten, nur
--      der Gewinner wird einmal in Weltkoordinaten umgerechnet.
--   2. KONTINENT -- nur wenn Stufe 1 nichts hergibt (Datenluecke, oder das Ziel
--      liegt schlicht woanders). Dann pro Zone der erste Spawnpunkt, Minimum
--      ueber den Kontinent. Ein anderer Kontinent ist KEINE ungenaue
--      Entfernung, sondern gar keine -- solche Zonen bleiben draussen.
--
-- Rueckgabe nil heisst durchgaengig "nicht aufloesbar", nie 0 und nie
-- unendlich: SkuDBs Spawn-Daten haben bekannte Luecken, und eine erfundene
-- Entfernung waere schlimmer als gar keine.
--
-- Mit der Entfernung kommen die WELTKOORDINATEN des Gewinnerpunktes zurueck.
-- Daraus macht SkuNav:GetDirectionToAsString die Himmelsrichtung -- dieselbe
-- Auskunft, die die Wegpunktlisten und der Minimap-Scanner schon geben.
-- BEWUSST die Himmelsrichtung und nicht die Uhrzeit (SkuNav:GetDirectionTo):
-- die Uhrzeit gilt relativ zur Blickrichtung und waere in dem Moment falsch, in
-- dem man sich dreht -- eine Menueliste wird aber einmal gebaut und dann
-- vorgelesen. Die Himmelsrichtung bleibt richtig, solange man stehen bleibt.
---------------------------------------------------------------------------------------------------------------------------------------

local _G = _G

SkuQuest = SkuQuest or LibStub("AceAddon-3.0"):NewAddon("SkuQuest", "AceConsole-3.0", "AceEvent-3.0")

SkuQuest.Proximity = SkuQuest.Proximity or {}
local P = SkuQuest.Proximity

-- Wie viele Kreaturen-/Objekt-IDs pro Quest hoechstens durchgerechnet werden.
-- Ein Sammel-Questziel kann dutzende Fallquellen haben; fuer "wie weit ist das
-- ungefaehr" reicht ein Ausschnitt, und die Liste wird bei jedem Menueaufbau
-- neu gerechnet -- das Skript-Budget der Hardcore-Realms ist hier die Grenze,
-- nicht die letzte Nachkommastelle.
local MAX_IDS_PER_QUEST = 12

---------------------------------------------------------------------------------------------------------------------------------------
-- Spielerkontext einmal pro Aufbau. Ohne Weltposition (Instanz, Schlachtfeld)
-- gibt es gar keine Entfernung -- dann nil, und die Liste kommt unsortiert
-- durch, statt mit Phantasiewerten.
function P:GetPlayerContext()
	if not SkuNav or not SkuNav.Geo then return nil end
	local tOkMap, tUiMapId = pcall(SkuNav.Geo.GetBestMapForUnit, SkuNav.Geo, "player")
	if not tOkMap or not tUiMapId then return nil end
	local tOkArea, tAreaId = pcall(SkuNav.Geo.GetAreaIdFromUiMapId, SkuNav.Geo, tUiMapId)
	if not tOkArea or not tAreaId then return nil end
	local tX, tY = UnitPosition("player")
	if not tX or not tY then return nil end
	local tOkCont, _, _, tContinentId = pcall(SkuNav.Geo.GetAreaData, SkuNav.Geo, tAreaId)
	-- Die Karten-ID der EIGENEN Zone kommt ueber den areaId-Umweg, damit sie zu
	-- den Schluesseln der Spawn-Tabelle passt (die ist nach areaId indiziert).
	local tOkOwn, tOwnUiMapId = pcall(SkuNav.Geo.GetUiMapIdFromAreaId, SkuNav.Geo, tAreaId)
	return {
		areaId = tAreaId,
		uiMapId = tOkOwn and tOwnUiMapId or nil,
		playerX = tX,
		playerY = tY,
		continentId = tOkCont and tContinentId or nil,
		-- Aufbau-lokaler Zwischenspeicher: GetAreaData und GetUiMapIdFromAreaId
		-- werden sonst pro Quest, pro ID und pro Zone erneut befragt.
		continentCache = {},
		uiMapCache = {},
	}
end

---------------------------------------------------------------------------------------------------------------------------------------
local function tAreaContinent(aCtx, aAreaId)
	local tCached = aCtx.continentCache[aAreaId]
	if tCached ~= nil then return tCached or nil end
	local tOk, _, _, tContinentId = pcall(SkuNav.Geo.GetAreaData, SkuNav.Geo, aAreaId)
	tContinentId = (tOk and tContinentId) or false
	aCtx.continentCache[aAreaId] = tContinentId
	return tContinentId or nil
end

---------------------------------------------------------------------------------------------------------------------------------------
local function tAreaUiMap(aCtx, aAreaId)
	local tCached = aCtx.uiMapCache[aAreaId]
	if tCached ~= nil then return tCached or nil end
	local tOk, tUiMapId = pcall(SkuNav.Geo.GetUiMapIdFromAreaId, SkuNav.Geo, aAreaId)
	tUiMapId = (tOk and tUiMapId) or false
	aCtx.uiMapCache[aAreaId] = tUiMapId
	return tUiMapId or nil
end

---------------------------------------------------------------------------------------------------------------------------------------
-- Rueckgabe: Entfernung, Welt-X, Welt-Y des Zielpunktes.
local function tWorldDistance(aCtx, aUiMapId, aMapX, aMapY)
	local tOkWorld, _, tWorldPos = pcall(C_Map.GetWorldPosFromMapPos, aUiMapId,
		CreateVector2D(tonumber(aMapX) / 100, tonumber(aMapY) / 100))
	if not tOkWorld or not tWorldPos then return nil end
	local tX, tY = tWorldPos:GetXY()
	if not tX then return nil end
	local tOkDist, tDist = pcall(SkuNav.Geo.Distance, SkuNav.Geo, aCtx.playerX, aCtx.playerY, tX, tY)
	if not tOkDist or not tDist then return nil end
	return tDist, tX, tY
end

---------------------------------------------------------------------------------------------------------------------------------------
-- Stufe 1: naechster Spawnpunkt in der Zone des Spielers.
function P:ZoneDistanceFromSpawns(aCtx, aSpawns)
	if not aCtx or not aCtx.uiMapId or not aSpawns then return nil end
	local tHere = aSpawns[aCtx.areaId]
	if not tHere then return nil end

	local tOkPos, tPlayerMapPos = pcall(C_Map.GetPlayerMapPosition, aCtx.uiMapId, "player")
	if not tOkPos or not tPlayerMapPos then return nil end
	local tPx, tPy = tPlayerMapPos:GetXY()
	if not tPx then return nil end

	local tBestX, tBestY, tBestSq
	for x = 1, #tHere do
		local tSx, tSy = tHere[x][1], tHere[x][2]
		if tSx and tSy and tSx ~= -1 and tSy ~= -1 then
			local tDx, tDy = (tSx / 100) - tPx, (tSy / 100) - tPy
			local tSq = tDx * tDx + tDy * tDy
			if not tBestSq or tSq < tBestSq then
				tBestSq, tBestX, tBestY = tSq, tSx, tSy
			end
		end
	end
	if not tBestX then return nil end

	return tWorldDistance(aCtx, aCtx.uiMapId, tBestX, tBestY)
end

---------------------------------------------------------------------------------------------------------------------------------------
-- Stufe 2: kuerzeste aufgezeichnete Entfernung ueber alle Zonen DESSELBEN
-- Kontinents.
function P:ContinentDistanceFromSpawns(aCtx, aSpawns)
	if not aCtx or not aSpawns or not aCtx.continentId then return nil end
	local tBest, tBestX, tBestY
	for tAreaId, tAreaSpawns in pairs(aSpawns) do
		local tSpawnX = tAreaSpawns and tAreaSpawns[1] and tAreaSpawns[1][1]
		local tSpawnY = tAreaSpawns and tAreaSpawns[1] and tAreaSpawns[1][2]
		if tSpawnX and tSpawnY and tSpawnX ~= -1 and tSpawnY ~= -1 then
			if tAreaContinent(aCtx, tAreaId) == aCtx.continentId then
				local tUiMapId = tAreaUiMap(aCtx, tAreaId)
				if tUiMapId then
					local tDist, tWx, tWy = tWorldDistance(aCtx, tUiMapId, tSpawnX, tSpawnY)
					if tDist and (not tBest or tDist < tBest) then
						tBest, tBestX, tBestY = tDist, tWx, tWy
					end
				end
			end
		end
	end
	return tBest, tBestX, tBestY
end

---------------------------------------------------------------------------------------------------------------------------------------
local function tNpcSpawns(aNpcId)
	local tData = SkuDB.NpcData and SkuDB.NpcData.Data and SkuDB.NpcData.Data[aNpcId]
	return tData and tData[SkuDB.NpcData.Keys["spawns"]] or nil
end

local function tObjectSpawns(aObjectId)
	local tData = SkuDB.objectDataTBC and SkuDB.objectDataTBC[aObjectId]
	return tData and tData[SkuDB.objectKeys["spawns"]] or nil
end

---------------------------------------------------------------------------------------------------------------------------------------
-- Beste Entfernung ueber eine Sammlung von Spawn-Tabellen. Erst die GANZE
-- Sammlung in der eigenen Zone -- eine Kreatur, die hier steht, schlaegt immer
-- eine, die zwei Zonen weiter genauer vermessen ist.
-- Rueckgabe: Entfernung, Stufe ("zone"/"continent"), Welt-X, Welt-Y.
function P:BestDistance(aCtx, aSpawnTables)
	if not aCtx or not aSpawnTables then return nil end
	local tBest, tBestX, tBestY
	for i = 1, #aSpawnTables do
		local tDist, tWx, tWy = self:ZoneDistanceFromSpawns(aCtx, aSpawnTables[i])
		if tDist and (not tBest or tDist < tBest) then
			tBest, tBestX, tBestY = tDist, tWx, tWy
		end
	end
	if tBest then return tBest, "zone", tBestX, tBestY end

	for i = 1, #aSpawnTables do
		local tDist, tWx, tWy = self:ContinentDistanceFromSpawns(aCtx, aSpawnTables[i])
		if tDist and (not tBest or tDist < tBest) then
			tBest, tBestX, tBestY = tDist, tWx, tWy
		end
	end
	if tBest then return tBest, "continent", tBestX, tBestY end
	return nil
end

---------------------------------------------------------------------------------------------------------------------------------------
-- Welche ZIELARTEN einer Quest noch offen sind, aus Blizzards eigener
-- Fortschrittsanzeige. Rueckgabe nil = keine Auskunft (Quest ohne Teilziele,
-- oder gar nichts mehr offen) -> dann zaehlt jede Art.
--
-- BEWUSST nur nach ART gefiltert, nicht nach einzelnem Teilziel: die
-- Reihenfolge in SkuDBs objectives-Tabelle und die Reihenfolge der
-- Fortschrittszeilen sind nirgends aneinander gebunden, ein Abgleich Zeile
-- gegen Eintrag waere geraten. Die Art dagegen liefert das Spiel selbst
-- ("monster"/"item"/"object"), und die passt eins zu eins auf die drei Listen.
local function tOpenObjectiveTypes(aLogIndex)
	if not aLogIndex or not _G.GetNumQuestLeaderBoards or not _G.GetQuestLogLeaderBoard then return nil end
	local tOkNum, tNum = pcall(_G.GetNumQuestLeaderBoards, aLogIndex)
	if not tOkNum or not tNum or tNum < 1 then return nil end
	local tTypes, tAny = {}, false
	for j = 1, tNum do
		local tOk, _, tType, tFinished = pcall(_G.GetQuestLogLeaderBoard, j, aLogIndex)
		if tOk and tType and not tFinished then
			tTypes[tType] = true
			tAny = true
		end
	end
	if not tAny then return nil end
	return tTypes
end

---------------------------------------------------------------------------------------------------------------------------------------
-- Quellen eines benoetigten Gegenstands -- eine Verschachtelungsebene tief,
-- derselbe npcDrops/itemDrops-Weg, den SkuQuest/Core schon fuer die Wegpunkte
-- benutzt. Objekt-Fallquellen (objectDrops) kommen mit: Truhen und Kraeuter
-- sind genauso ein Ort, an den man laufen muss.
local function tCollectItemSources(aItemId, aNpcIds, aObjectIds)
	local tItemData = SkuDB.itemDataTBC and SkuDB.itemDataTBC[aItemId]
	if not tItemData then return end
	local tDrops = tItemData[SkuDB.itemKeys["npcDrops"]]
	if tDrops then
		for _, tNpcId in ipairs(tDrops) do aNpcIds[#aNpcIds + 1] = tNpcId end
	end
	local tObjDrops = tItemData[SkuDB.itemKeys["objectDrops"]]
	if tObjDrops then
		for _, tObjId in ipairs(tObjDrops) do aObjectIds[#aObjectIds + 1] = tObjId end
	end
	local tSubItems = tItemData[SkuDB.itemKeys["itemDrops"]]
	if tSubItems then
		for _, tSubItemId in ipairs(tSubItems) do
			local tSubData = SkuDB.itemDataTBC and SkuDB.itemDataTBC[tSubItemId]
			local tSubDrops = tSubData and tSubData[SkuDB.itemKeys["npcDrops"]]
			if tSubDrops then
				for _, tNpcId in ipairs(tSubDrops) do aNpcIds[#aNpcIds + 1] = tNpcId end
			end
		end
	end
end

---------------------------------------------------------------------------------------------------------------------------------------
local function tSpawnTablesFor(aNpcIds, aObjectIds)
	local tTables = {}
	for i = 1, math.min(#aNpcIds, MAX_IDS_PER_QUEST) do
		local tSpawns = tNpcSpawns(aNpcIds[i])
		if tSpawns then tTables[#tTables + 1] = tSpawns end
	end
	for i = 1, math.min(#aObjectIds, MAX_IDS_PER_QUEST) do
		local tSpawns = tObjectSpawns(aObjectIds[i])
		if tSpawns then tTables[#tTables + 1] = tSpawns end
	end
	return tTables
end

---------------------------------------------------------------------------------------------------------------------------------------
local function tAppendIds(aList, aSource)
	if not aSource then return end
	for _, v in ipairs(aSource) do
		local tId = (type(v) == "number") and v or (type(v) == "table" and v[1] or nil)
		if type(tId) == "number" then aList[#aList + 1] = tId end
	end
end

---------------------------------------------------------------------------------------------------------------------------------------
-- Entfernung zum ABGABE-Ort einer Quest (finishedBy: Kreaturen und Objekte).
function P:GetTurnInDistance(aCtx, aQuestId)
	local tData = SkuDB.questDataTBC and SkuDB.questDataTBC[aQuestId]
	local tFinishedBy = tData and tData[SkuDB.questKeys["finishedBy"]]
	if not tFinishedBy then return nil end

	local tNpcIds, tObjectIds = {}, {}
	tAppendIds(tNpcIds, tFinishedBy[1])
	tAppendIds(tObjectIds, tFinishedBy[2])
	return self:BestDistance(aCtx, tSpawnTablesFor(tNpcIds, tObjectIds))
end

---------------------------------------------------------------------------------------------------------------------------------------
-- Entfernung zum naechsten OFFENEN Questziel.
--
-- Alle Listen werden gelesen -- eine Quest mit "toete 8 Woelfe UND sammle 5
-- Felle" haette sonst nur die Woelfe. (SkuQuest:GetQuestTargetGroups macht das
-- inzwischen genauso; dieser Pfad hier war der Vorreiter und bleibt separat,
-- weil er zusaetzlich je Teilziel auf offen/erledigt filtert.)
function P:GetObjectiveDistance(aCtx, aQuestId, aLogIndex)
	local tData = SkuDB.questDataTBC and SkuDB.questDataTBC[aQuestId]
	if not tData then return nil end
	local tObjectives = tData[SkuDB.questKeys["objectives"]]
	local tOpenTypes = tOpenObjectiveTypes(aLogIndex)

	local tNpcIds, tObjectIds = {}, {}
	if tObjectives then
		if not tOpenTypes or tOpenTypes["monster"] then
			tAppendIds(tNpcIds, tObjectives[1])
			if tObjectives[5] then tAppendIds(tNpcIds, tObjectives[5][1]) end
		end
		if not tOpenTypes or tOpenTypes["object"] then
			tAppendIds(tObjectIds, tObjectives[2])
		end
		if (not tOpenTypes or tOpenTypes["item"]) and tObjectives[3] then
			local tItemIds = {}
			tAppendIds(tItemIds, tObjectives[3])
			for i = 1, math.min(#tItemIds, MAX_IDS_PER_QUEST) do
				tCollectItemSources(tItemIds[i], tNpcIds, tObjectIds)
			end
		end
	end

	local tDist, tTier, tWx, tWy = self:BestDistance(aCtx, tSpawnTablesFor(tNpcIds, tObjectIds))
	if tDist then return tDist, tTier, tWx, tWy end

	-- Erkundungsziel: kein Spawn, sondern eine feste Stelle in der Welt. Die
	-- triggerEnd-Tabelle ist nach areaId gekeyt wie eine Spawn-Tabelle, also
	-- laeuft sie durch dieselbe Rechnung.
	local tTriggerEnd = tData[SkuDB.questKeys["triggerEnd"]]
	if tTriggerEnd and tTriggerEnd[2] then
		return self:BestDistance(aCtx, {tTriggerEnd[2]})
	end
	return nil
end

---------------------------------------------------------------------------------------------------------------------------------------
-- Was bei DIESER Quest gerade zaehlt: bei gemeldeter Fertigstellung die Abgabe,
-- sonst das offene Ziel. Rueckgabe: Entfernung (Meter, ganzzahlig), Art
-- ("turnin"/"objective"), Stufe ("zone"/"continent"), Welt-X, Welt-Y. Alles nil
-- = nicht aufloesbar; der Aufrufer haengt solche Quests ans Listenende, statt
-- sie zu verschweigen.
function P:GetQuestProximity(aCtx, aQuestId, aLogIndex, aIsComplete)
	if not aCtx or not aQuestId then return nil end

	if aIsComplete == 1 then
		local tDist, tTier, tWx, tWy = self:GetTurnInDistance(aCtx, aQuestId)
		if tDist then return tDist, "turnin", tTier, tWx, tWy end
		return nil
	end

	local tDist, tTier, tWx, tWy = self:GetObjectiveDistance(aCtx, aQuestId, aLogIndex)
	if tDist then return tDist, "objective", tTier, tWx, tWy end

	-- Auto-Complete-Quests (keine Teilziele, kein triggerEnd) haben nur einen
	-- Abgabe-Ort -- der ist dann das Naechste, was zu tun ist.
	tDist, tTier, tWx, tWy = self:GetTurnInDistance(aCtx, aQuestId)
	if tDist then return tDist, "turnin", tTier, tWx, tWy end
	return nil
end

---------------------------------------------------------------------------------------------------------------------------------------
-- [43.11] "Sortierungsoptionen" in "Aktuelle Quests" (taken over from Sku-Ever): how far away is the turn-in or the nearest open
-- objective of a quest, in which order do the quests stand, and what does an entry say. The menu is built in SkuQuest/Options.lua.
--
-- This part has its own distance search and leaves "Quests in der Nähe" above untouched. There the own zone always wins, and any other
-- zone counts with its first recorded spot only. That is good enough for a rough number, but not for an ORDER across zones. Here every
-- recorded spot on the continent counts and the nearest one wins. This is affordable because the map-to-world conversion is derived
-- once per map and is plain arithmetic afterwards (the same way SkuNav builds its waypoint cache).
---------------------------------------------------------------------------------------------------------------------------------------
local L = Sku.L

local function tProbeWorld(aUiMapId, aX, aY)
	local _, tPos = C_Map.GetWorldPosFromMapPos(aUiMapId, CreateVector2D(aX, aY))
	if tPos then return tPos:GetXY() end
end

-- [uiMapId] = the conversion {x, x per mapX, x per mapY, y, y per mapX, y per mapY}, or false for a map that has no plain one
local tMapTransforms = {}
local function tWorldFromMap(aUiMapId, aX, aY)
	local t = tMapTransforms[aUiMapId]
	if t == nil then
		t = false
		local x00, y00 = tProbeWorld(aUiMapId, 0, 0)
		local x10, y10 = tProbeWorld(aUiMapId, 1, 0)
		local x01, y01 = tProbeWorld(aUiMapId, 0, 1)
		local xC, yC = tProbeWorld(aUiMapId, 0.5, 0.5)
		if x00 and x10 and x01 and xC then
			local tNew = {x00, x10 - x00, x01 - x00, y00, y10 - y00, y01 - y00}
			-- checked against the center of the map; if it does not fit, every spot is asked from the game instead
			if math.abs(x00 + (tNew[2] + tNew[3]) * 0.5 - xC) <= 0.05 and math.abs(y00 + (tNew[5] + tNew[6]) * 0.5 - yC) <= 0.05 then
				t = tNew
			end
		end
		tMapTransforms[aUiMapId] = t
	end
	if t == false then return tProbeWorld(aUiMapId, aX, aY) end
	return t[1] + t[2] * aX + t[3] * aY, t[4] + t[5] * aX + t[6] * aY
end

---------------------------------------------------------------------------------------------------------------------------------------
-- The player once per build. nil when there can be no correct distances: without a world position (instance, battleground), and in the
-- first seconds after login while SkuDB is still being built (half the data would give wrong distances).
function P:GetSortContext()
	for _, tFamily in ipairs({"quests", "creatures", "objects", "items"}) do
		if not Sku:IsDataReady("skudb."..tFamily) then return nil end
	end
	-- the continent comes with the position, not from the zone as in GetPlayerContext: in some caves and subzones the game names no zone
	local tX, tY, _, tContinentId = UnitPosition("player")
	if not tX or not tY or not tContinentId then return nil end
	return {playerX = tX, playerY = tY, continentId = tContinentId, continentCache = {}, uiMapCache = {}}
end

-- Distance (whole meters) and compass direction ("" when there is none) to the nearest spot of a collection of spawn tables
-- ({[areaId] = {{x, y}, ...}}), or nil. Zones on another continent do not count: a distance to them would be nonsense.
local function tNearestSpot(aCtx, aSpawnTables)
	local tBestSq, tBestX, tBestY
	for i = 1, #aSpawnTables do
		for tAreaId, tSpots in pairs(aSpawnTables[i]) do
			local tUiMapId = tAreaContinent(aCtx, tAreaId) == aCtx.continentId and tAreaUiMap(aCtx, tAreaId)
			if tUiMapId then
				for x = 1, #tSpots do
					local tMapX, tMapY = tonumber(tSpots[x][1]), tonumber(tSpots[x][2])
					if tMapX and tMapY and tMapX ~= -1 and tMapY ~= -1 then
						local tX, tY = tWorldFromMap(tUiMapId, tMapX / 100, tMapY / 100)
						if tX then
							local tSq = (tX - aCtx.playerX) ^ 2 + (tY - aCtx.playerY) ^ 2
							if not tBestSq or tSq < tBestSq then tBestSq, tBestX, tBestY = tSq, tX, tY end
						end
					end
				end
			end
		end
	end
	if not tBestSq then return nil end
	return math.floor(math.sqrt(tBestSq) + 0.5), SkuNav.Geo:GetDirectionToAsString(tBestX, tBestY)
end

---------------------------------------------------------------------------------------------------------------------------------------
local function tHasEntries(aList)
	return type(aList) == "table" and next(aList) ~= nil
end

-- A field of a quest in SkuDB, nil also for a quest SkuDB does not know.
local function tQuestField(aQuestId, aKey)
	local tData = SkuDB.questDataTBC[aQuestId]
	return tData and tData[SkuDB.questKeys[aKey]]
end

-- The spawn tables of ALL creatures and objects, without the limit of tSpawnTablesFor: the nearest one may be the last in the list.
local function tAllSpawnTables(aNpcIds, aObjectIds)
	local tTables = {}
	for i = 1, #aNpcIds do tTables[#tTables + 1] = tNpcSpawns(aNpcIds[i]) end
	for i = 1, #aObjectIds do tTables[#tTables + 1] = tObjectSpawns(aObjectIds[i]) end
	return tTables
end

---------------------------------------------------------------------------------------------------------------------------------------
-- The progress lines of the game: {{kind, text, isFinished}, ...}
local function tReadProgress(aLogIndex)
	local tLines = {}
	for j = 1, GetNumQuestLeaderBoards(aLogIndex) or 0 do
		local tText, tKind, tFinished = GetQuestLogLeaderBoard(j, aLogIndex)
		if tKind then
			tLines[#tLines + 1] = {kind = tKind, text = tText, isFinished = tFinished and true or false}
		end
	end
	return tLines
end

-- Only the letters and digits of a text, without the counter, case and accents: "Nachtsäbler-Fangzahn: 3/3" and
-- "Nachtsäblerfangzahn" become the same, "XT:4" and "XT:9" stay different. Read at call time: SkuOptions loads after this file.
local function tPlain(aText)
	local tText = string.gsub(aText or "", "%d+%s*/%s*%d+", "")
	return (string.gsub(string.lower(SkuOptions.FoldAccents(tText)), "[^a-z0-9]", ""))
end

-- What the game writes behind the name of a creature: "Gnoll der Moosfelle getötet: 3/15"
local KILLED_WORDS = {"", "getotet", "slain", "killed", "tue", "tues", "vaincu", "vaincus"}

local function tLineNames(aLine, aName)
	if aName == "" then return false end
	for _, tWord in ipairs(KILLED_WORDS) do
		if aLine == aName..tWord then return true end
	end
	return false
end

local function tName(aTable, aId)
	local tEntry = aTable and ((aTable[Sku.Loc] and aTable[Sku.Loc][aId]) or (aTable["enUS"] and aTable["enUS"][aId]))
	if type(tEntry) == "table" then tEntry = tEntry[1] end
	return type(tEntry) == "string" and tEntry or nil
end

-- aNameId: whose name the progress line carries
local function tAddObjective(aObjectives, aKind, aNames, aIds, aNameId, aText)
	local tObjective = {kind = aKind, ids = aIds, names = {}}
	tObjective.names[tPlain(tName(aNames, aNameId))] = true
	if type(aText) == "string" then tObjective.names[tPlain(aText)] = true end
	aObjectives[#aObjectives + 1] = tObjective
end

-- aSource: a list of IDs or {ID, text}
local function tAddList(aObjectives, aSource, aKind, aNames)
	for _, v in pairs(aSource or {}) do
		local tId, tText = v, nil
		if type(v) == "table" then tId, tText = v[1], v[2] end
		if type(tId) == "number" then tAddObjective(aObjectives, aKind, aNames, {tId}, tId, tText) end
	end
end

-- The objectives of a quest in SkuDB as {{kind, ids, names}, ...}. A shared counter ("8 of these three kinds") is one objective.
local function tReadObjectives(aQuestId)
	local tObjectives = {}
	local tLists = tQuestField(aQuestId, "objectives") or {}
	tAddList(tObjectives, tLists[1], "monster", SkuDB.NpcData.Names)
	tAddList(tObjectives, tLists[2], "object", SkuDB.objectLookup)
	tAddList(tObjectives, tLists[3], "item", SkuDB.itemLookup)
	local tCredit = tLists[5]
	if tHasEntries(tCredit) then
		-- two layouts: {{ids}, base, text} or a list of these; the data pack for Forever has another number behind it, not a creature
		local tFirst = tCredit[1]
		local tGroups = type(tFirst) == "table" and type(tFirst[1]) == "number" and {tCredit} or tCredit
		for _, tGroup in pairs(tGroups) do
			local tIds = {}
			tAppendIds(tIds, tGroup[1])
			tAppendIds(tIds, {tGroup[2]})
			-- the line carries the base creature or the text: the name of any other member proves nothing about the counter
			if #tIds > 0 then tAddObjective(tObjectives, "monster", SkuDB.NpcData.Names, tIds, tGroup[2], tGroup[3]) end
		end
	end
	return tObjectives
end

-- Marks the objectives of one kind that are done for certain (isDone). The order of SkuDB's objectives and of the progress lines is
-- tied nowhere, so they are matched by name; if exactly one objective and one line are left over, they belong together. Whatever
-- stays uncertain counts as open: a creature that is still needed must never drop out.
local function tMarkDone(aObjectives, aLines)
	local tFinished = 0
	for _, tLine in ipairs(aLines) do
		if tLine.isFinished then tFinished = tFinished + 1 end
	end
	if tFinished == 0 then return end
	-- fewer lines than objectives: the game names some of them under another kind, these lines say nothing about those
	if tFinished == #aLines and #aLines >= #aObjectives then
		for _, tObjective in ipairs(aObjectives) do tObjective.isDone = true end
		return
	end
	local tLeftObjectives, tLeftLines, tUsed = {}, {}, {}
	local function tMatch(aObjective)
		local tIsShared = #aObjective.ids > 1
		local tFound, tAllFinished = false, true
		for tIndex, tLine in ipairs(aLines) do
			for tObjectiveName in pairs(aObjective.names) do
				if tLineNames(tPlain(tLine.text), tObjectiveName) then
					-- a line that already names a single creature proves nothing about a shared counter of the same name
					if not tLine.isFinished or (tIsShared and tUsed[tIndex]) then tAllFinished = false end
					tFound, tUsed[tIndex] = true, true
					break
				end
			end
		end
		if tFound then
			aObjective.isDone = tAllFinished
		else
			tLeftObjectives[#tLeftObjectives + 1] = aObjective
		end
	end
	for _, tObjective in ipairs(aObjectives) do
		if #tObjective.ids == 1 then tMatch(tObjective) end
	end
	for _, tObjective in ipairs(aObjectives) do
		if #tObjective.ids > 1 then tMatch(tObjective) end
	end
	for tIndex, tLine in ipairs(aLines) do
		if not tUsed[tIndex] then tLeftLines[#tLeftLines + 1] = tLine end
	end
	if #tLeftObjectives == 1 and #tLeftLines == 1 then
		tLeftObjectives[1].isDone = tLeftLines[1].isFinished
	end
end

local function tObjectivesWithState(aQuestId, aLines)
	local tObjectives = tReadObjectives(aQuestId)
	local tByKind = {}
	for _, tObjective in ipairs(tObjectives) do
		tByKind[tObjective.kind] = tByKind[tObjective.kind] or {}
		table.insert(tByKind[tObjective.kind], tObjective)
	end
	for tKind, tOfKind in pairs(tByKind) do
		local tLines = {}
		for _, tLine in ipairs(aLines) do
			if tLine.kind == tKind then tLines[#tLines + 1] = tLine end
		end
		tMarkDone(tOfKind, tLines)
	end
	return tObjectives, tByKind
end

-- The creatures and objects of an objective; for an item those it comes from.
local function tCollectSources(aObjective, aNpcIds, aObjectIds)
	if aObjective.kind == "monster" then
		tAppendIds(aNpcIds, aObjective.ids)
	elseif aObjective.kind == "object" then
		tAppendIds(aObjectIds, aObjective.ids)
	else
		for _, tItemId in ipairs(aObjective.ids) do
			tCollectItemSources(tItemId, aNpcIds, aObjectIds)
		end
	end
end

---------------------------------------------------------------------------------------------------------------------------------------
-- Which kinds of objectives count for the distance: {monster = bool, object = bool, item = bool, trigger = bool}.
-- A kind the quest has a list for counts while one of its lines is open. An open line of any other kind ("event", "log", or "object"
-- in a quest without an object list) means the trigger spot. Without a trigger spot it can only mean a list the game does not name.
-- If the game names nothing open, everything counts. One rare case stays wrong: the trigger spot is done and SkuDB lacks the list of
-- another open objective, then the trigger spot still counts.
-- Second value: the game names an open objective at all.
local function tCountingKinds(aLines, aHasList, aHasTriggerSpots)
	local tOpen = {} -- [kind] = true/false for the kinds with a list, nil = the game does not name it
	local tOtherOpen, tAnyOpen = false, false
	for _, tLine in ipairs(aLines) do
		tAnyOpen = tAnyOpen or not tLine.isFinished
		if aHasList[tLine.kind] then
			tOpen[tLine.kind] = tOpen[tLine.kind] or not tLine.isFinished
		elseif not tLine.isFinished then
			tOtherOpen = true
		end
	end
	local tKinds = {trigger = tOtherOpen or not tAnyOpen}
	for tKind in pairs(aHasList) do
		tKinds[tKind] = tOpen[tKind] or not tAnyOpen or (tOtherOpen and not aHasTriggerSpots and tOpen[tKind] == nil)
	end
	return tKinds, tAnyOpen
end

---------------------------------------------------------------------------------------------------------------------------------------
-- Distance and direction to where a quest is handed in (creatures and objects), or nil.
local function tTurnInDistance(aCtx, aQuestId)
	local tFinishedBy = tQuestField(aQuestId, "finishedBy") or {}
	local tNpcIds, tObjectIds = {}, {}
	tAppendIds(tNpcIds, tFinishedBy[1])
	tAppendIds(tObjectIds, tFinishedBy[2])
	return tNearestSpot(aCtx, tAllSpawnTables(tNpcIds, tObjectIds))
end

-- Distance and direction to the nearest open objective, or nil.
local function tOpenObjectiveDistance(aCtx, aQuestId, aLogIndex)
	local tTriggerEnd = tQuestField(aQuestId, "triggerEnd")
	local tTriggerSpots = tTriggerEnd and tTriggerEnd[2]
	local tLines = tReadProgress(aLogIndex)
	local tObjectives, tByKind = tObjectivesWithState(aQuestId, tLines)
	local tKinds, tAnyOpen = tCountingKinds(tLines, tByKind, tTriggerSpots ~= nil)

	local tNpcIds, tObjectIds = {}, {}
	for _, tObjective in ipairs(tObjectives) do
		if tKinds[tObjective.kind] and not (tAnyOpen and tObjective.isDone) then
			tCollectSources(tObjective, tNpcIds, tObjectIds)
		end
	end

	local tTables = tAllSpawnTables(tNpcIds, tObjectIds)
	if tKinds.trigger and tTriggerSpots then
		-- an exploration objective: a fixed spot, stored in the layout of a spawn table
		tTables[#tTables + 1] = tTriggerSpots
	end
	return tNearestSpot(aCtx, tTables)
end

---------------------------------------------------------------------------------------------------------------------------------------
-- A quest without an objective in SkuDB only sends the player to somebody: its turn-in is what is to be done. The progress lines of
-- the game do not tell this: many "bring this to ..." quests have one, and they can arrive late after login.
local function tHasObjectives(aQuestId)
	if tQuestField(aQuestId, "triggerEnd") then return true end
	for _, tList in pairs(tQuestField(aQuestId, "objectives") or {}) do
		if tHasEntries(tList) then return true end
	end
	return false
end

---------------------------------------------------------------------------------------------------------------------------------------
-- The distance that counts for a quest in a sort mode other than alphabetical. aIsComplete: 1 = complete, -1 = failed, nil = open.
-- Returns: distance or nil, direction, true when it leads to the turn-in although the entry of an open quest suggests an objective.
function P:GetSortDistance(aCtx, aQuestId, aLogIndex, aIsComplete, aMode)
	if aIsComplete == -1 then return nil end
	if aIsComplete == 1 or aMode == "turnin" then
		return tTurnInDistance(aCtx, aQuestId)
	end
	if tHasObjectives(aQuestId) then
		return tOpenObjectiveDistance(aCtx, aQuestId, aLogIndex)
	end
	local tDistance, tDirection = tTurnInDistance(aCtx, aQuestId)
	return tDistance, tDirection, true
end

---------------------------------------------------------------------------------------------------------------------------------------
-- Which block of the list a quest belongs to; failed quests always come last.
local function tSortGroup(aIsComplete, aMode)
	if aMode == "alphabetical" then return 1 end
	if aIsComplete == -1 then return 3 end
	if aMode == "turnin" then return aIsComplete == 1 and 1 or 2 end
	if aMode == "objective" then return aIsComplete == 1 and 2 or 1 end
	return 1
end

-- Sorts the rows of the quest log in place: block, then distance (unknown last), then name, then place in the quest log.
-- Row: {isComplete, distance, sortName, logIndex}.
function P:SortRows(aRows, aMode)
	table.sort(aRows, function(a, b)
		local tGroupA, tGroupB = tSortGroup(a.isComplete, aMode), tSortGroup(b.isComplete, aMode)
		if tGroupA ~= tGroupB then return tGroupA < tGroupB end
		if a.distance ~= b.distance then
			if not a.distance then return false end
			if not b.distance then return true end
			return a.distance < b.distance
		end
		if a.sortName ~= b.sortName then return a.sortName < b.sortName end
		return a.logIndex < b.logIndex
	end)
end

---------------------------------------------------------------------------------------------------------------------------------------
-- What follows the quest name in an entry: ";120 Meter;nord", ";Questabgabe;200 Meter;west", ";Entfernung unbekannt" or nothing.
-- The direction is there from one meter on, on purpose independent of showGlobalDirectionInWaypointLists.
-- aHasContext: distances were computed (never in alphabetical order). Without a position no quest has one, and saying so on every entry
-- helps nobody.
function P:GetDistanceText(aRow, aHasContext)
	if aRow.isComplete == -1 or not aHasContext then return "" end
	if not aRow.distance then return ";"..L["Entfernung unbekannt"] end
	local tHasDirection = aRow.distance > 0 and (aRow.direction or "") ~= ""
	return (aRow.isTurnIn and ";"..L["Questabgabe"] or "")..";"..aRow.distance..L[";Meter"]..(tHasDirection and ";"..aRow.direction or "")
end

---------------------------------------------------------------------------------------------------------------------------------------
-- [43.12] The same for the targets inside a quest ("Annahme", "Ziel", "Abgabe"), taken over from Sku-Ever.
-- Distance and direction to the nearest spot of one target, or nil. aSpots: a list of spawn tables, or {worldX, worldY} for a waypoint.
function P:GetNearestSpot(aCtx, aSpots)
	if aSpots.worldX then
		local tDistance = math.sqrt((aSpots.worldX - aCtx.playerX) ^ 2 + (aSpots.worldY - aCtx.playerY) ^ 2)
		return math.floor(tDistance + 0.5), SkuNav.Geo:GetDirectionToAsString(aSpots.worldX, aSpots.worldY)
	end
	return tNearestSpot(aCtx, aSpots)
end

-- the objective kinds of the game for the group types of SkuQuest:GetQuestTargetGroups
local KIND_BY_GROUP_TYPE = {creature = "monster", object = "object", item = "item"}

-- Parts the groups of SkuQuest:GetQuestTargetGroups into those with open and those with done targets. Done is only what is done for
-- certain, see tMarkDone; an ID that also belongs to an open objective is open. aLogIndex nil: nothing is done.
function P:SplitTargetGroups(aGroups, aQuestId, aLogIndex)
	if not aLogIndex then return aGroups, {} end
	local _, _, _, _, _, tIsComplete = GetQuestLogTitle(aLogIndex)
	if tIsComplete == 1 then return {}, aGroups end

	local tLines = tReadProgress(aLogIndex)
	-- [kind][id] = true only if every objective with this ID is done
	local tDoneIds = {monster = {}, object = {}, item = {}}
	for _, tObjective in ipairs((tObjectivesWithState(aQuestId, tLines))) do
		local tIds = tDoneIds[tObjective.kind]
		for _, tId in ipairs(tObjective.ids) do
			tIds[tId] = tIds[tId] ~= false and tObjective.isDone or false
		end
	end
	-- the trigger spot has no name to match: it is done when the game has "event" lines (nil: none) and all of them are finished
	local tIsEventDone
	for _, tLine in ipairs(tLines) do
		if tLine.kind == "event" then tIsEventDone = tIsEventDone ~= false and tLine.isFinished end
	end

	local tOpenGroups, tDoneGroups = {}, {}
	for _, tGroup in ipairs(aGroups) do
		local tKind = KIND_BY_GROUP_TYPE[tGroup.type]
		local tOpen, tDone = {}, {}
		for _, tTarget in ipairs(tGroup.targets) do
			local tIsDone = tIsEventDone
			if tKind then tIsDone = tDoneIds[tKind][tTarget] end
			table.insert(tIsDone and tDone or tOpen, tTarget)
		end
		tOpenGroups[#tOpenGroups + 1] = {targets = tOpen, type = tGroup.type}
		tDoneGroups[#tDoneGroups + 1] = {targets = tDone, type = tGroup.type}
	end
	return tOpenGroups, tDoneGroups
end

-- Sorts the targets of a quest in place: open before done, then by distance, then unknown distance, then other continent, then by name.
-- Row: {name, isDone, isOtherContinent, distance, direction}. Without a position the last three are missing: the names decide.
function P:SortTargets(aRows)
	for _, tRow in ipairs(aRows) do
		tRow.sortName = string.lower(SkuOptions.FoldAccents(tRow.name))
		tRow.sortGroup = (tRow.isDone and 10 or 0) + (tRow.isOtherContinent and 3 or tRow.distance and 1 or 2)
	end
	table.sort(aRows, function(a, b)
		if a.sortGroup ~= b.sortGroup then return a.sortGroup < b.sortGroup end
		if a.distance ~= b.distance then return (a.distance or 0) < (b.distance or 0) end
		if a.sortName ~= b.sortName then return a.sortName < b.sortName end
		return a.name < b.name
	end)
end

-- What the entry of a target says: "(Fertig) Gnoll;120 Meter;nord", "Gnoll;Anderer Kontinent", "Gnoll;Entfernung unbekannt" or the name.
function P:GetTargetText(aRow, aHasContext)
	local tText = (aRow.isDone and L["(Fertig) "] or "")..aRow.name
	if aRow.isOtherContinent then return tText..";"..L["Anderer Kontinent"] end
	return tText..self:GetDistanceText(aRow, aHasContext)
end
