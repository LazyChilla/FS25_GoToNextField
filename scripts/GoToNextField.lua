-- GoToNextField.lua v2.6.46
-- Shift+N kurz = toggle, lang = Auswahlmodus mit Maus
-- VERIFIZIERT aus FS25 Lua API (MyGameSteamOfficial/fs25-lua-api):
--   Mower:    spec_mower.fruitTypeConverters (Keys=erlaubte Früchte)
--   Cutter:   spec_cutter.fruitTypeIndices, spec_cutter.allowsForageGrowthState
--   Weeder:   spec_weeder.isHoeWeeder (nicht isHoe!)
--   Roller:   spec_roller.grassFruitTypes = {FruitType.GRASS, FruitType.MEADOW}
--   Mulcher:  fruitType.isCultivationAllowed + mulchedState
--   SowingMachine: spec_sowingMachine.seeds (Liste der säbaren FruitTypes)
--   Tedder:   arbeitet auf FillType.GRASS_WINDROW (Schwad)
--   Baler:    getFillUnitSupportedFillTypes → Schwad-FillTypes
--   Sprayer:  getExternalFill → LIQUIDMANURE/DIGESTATE/HERBICIDE

GoToNextField = {}
GoToNextField.VERSION         = "v1.0.0.0"  -- Erst-Release
GoToNextField.isVisible       = false
GoToNextField.displayLines    = {}
GoToNextField.updateTimer     = 0
GoToNextField.UPDATE_INTERVAL = 2000
GoToNextField.myFarmId        = nil
GoToNextField.keyWasDown      = false
GoToNextField.keyHoldTimer    = 0
GoToNextField.KEY_LONG_PRESS  = 600
GoToNextField.longPressHandled= false
GoToNextField.selectMode      = false
GoToNextField.hoveredLine     = nil
GoToNextField.lineRects       = {}
GoToNextField.excluded        = {}
GoToNextField.excludedLoaded  = false
-- v2.7.16: "erledigt bis zur naechsten Frucht" (pro Kategorie, an die aktuelle
-- Frucht gekoppelt). Wird gespeichert; raeumt sich beim Fruchtwechsel selbst auf.
GoToNextField.doneByCat       = {}   -- [catKey][fieldKey] = fruitTypeIndex
GoToNextField._activeCatKey   = nil  -- Kategorie der aktuellen Ansicht (fuer Rechtsklick)
GoToNextField._fieldFruit     = {}   -- [fieldKey] = aktuelle fruitTypeIndex (fuer Rechtsklick)
GoToNextField.mapHotspots     = {}  -- aktive Karten-Marker
-- v2.7.15: Karten-Labels an/aus (nur Laufzeit -- bewusst NICHT gespeichert,
-- bei Spielneustart wieder AN; innerhalb der Sitzung konsistent).
GoToNextField.mapLabelsVisible = true
GoToNextField._lastMatches    = {}  -- fuers sofortige Neu-/Ausblenden beim Toggle

-- v2.8.0: Einstellbare Anzeige-Schwellen (pro Spieler LOKAL, global gespeichert
-- in modSettings -> gilt savegame-uebergreifend). Werte werden per Regler im
-- Giants-Einstellungsmenue geaendert (eigener "GoTo"-Abschnitt, siehe unten).
GoToNextField.settings = {
    nThreshold = 80,    -- Duenger: Feld zeigen wenn N < X kg/ha
    limePh     = 6.5,   -- Kalk:    Feld zeigen wenn pH < X (nur mit PF)
    stonePct   = 0.1,   -- Steine:  Feld zeigen ab X % Bedeckung
    careWarnOn = true,  -- Pflegereifen-[!] anzeigen ja/nein
    mapLabels  = true,  -- v2.8.3: GoTo-Karten-Marker anzeigen ja/nein (Ersatz fuer den
                        -- nicht funktionierenden Karten-Button; jetzt im Einstellungsmenue)
}
-- Erlaubte Stufen je Regler (Index <-> Wert). Reihenfolge = Regler-Reihenfolge.
GoToNextField.SETTINGS_STEPS = {
    nThreshold = {20, 30, 40, 50, 60, 70, 80, 90, 100, 110, 120, 140, 160},
    limePh     = {5.0, 5.25, 5.5, 5.75, 6.0, 6.25, 6.5, 6.75, 7.0},
    stonePct   = {0.1, 0.25, 0.5, 1.0, 2.0, 5.0},
}

-- Farben für Giants/GoTo-Markierung (HUD-Liste + Map-Labels)
-- Giants = Blau (1:1 Engine-Markierung, z.B. Bodenbeschaffenheits-Karte)
-- GoTo   = Gelb/Gold (unsere verfeinerte Logik)
-- beide  = Gruen (Giants UND GoTo stimmen ueberein)
GoToNextField.COLOR_GIANTS = {0.20, 0.60, 1.00}  -- Giants-Blau (satt)
GoToNextField.COLOR_GOTO   = {1.00, 0.82, 0.00}  -- GoTo-Gold (satt)
GoToNextField.COLOR_BOTH   = {0.20, 1.00, 0.30}  -- Beide-Grün (satt)

-- ============================================================
-- l10n-Helfer (Projekt-Konvention, siehe FS25_Modding_Architektur.md
-- "l10n-Konvention: Text-IDs statt fest eingebauter Saetze")
-- Analog FarmAssistants InGameMenuFA:t(), hier standalone da GoToNextField
-- keine GUI-Klasseninstanz mit self.i18n hat -- nutzt direkt g_i18n.
-- ============================================================
local function T(key, ...)
    local template = g_i18n and g_i18n:getText(key)
    if template == nil or template == key then
        return key  -- Text-ID fehlt -- lieber ID zeigen als abstuerzen
    end
    if select("#", ...) == 0 then return template end
    return string.format(template, ...)
end

-- v1.0.0.0: zentraler Debug-Schalter. Im Release AUS -> Routine-/Diagnose-Prints
-- stumm. Startzeile + Konsolen-Dump-Befehle + Fehlerpfade bleiben immer sichtbar.
GoToNextField.DEBUG = false
local function dbg(msg) if GoToNextField.DEBUG then print(msg) end end


-- ============================================================
-- Persistenz via Utils.appendedFunction - verifiziert aus EasyDevControls main.lua
-- FSCareerMissionInfo.saveToXMLFile → Speichern
-- FSBaseMission.onFinishedLoading   → Laden
-- ============================================================
local function saveExcluded(missionInfo)
    if not missionInfo or not missionInfo.isValid then return end
    if not missionInfo.savegameDirectory then return end  -- neuer Spielstand, Ordner existiert noch nicht
    local path = missionInfo.savegameDirectory .. "/GoToNextField_excluded.xml"
    local xmlFile = XMLFile.create("GoToNextFieldEx", path, "excluded")
    if not xmlFile then
        print("[GoToNextField] FEHLER: XML konnte nicht erstellt werden: " .. path)
        return
    end
    local i = 0
    for key in pairs(GoToNextField.excluded) do
        xmlFile:setString(string.format("excluded.field(%d)#key", i), key)
        i = i + 1
    end
    -- v2.7.16: "erledigt bis naechste Frucht"-Eintraege
    local j = 0
    for cat, fields in pairs(GoToNextField.doneByCat) do
        for fkey, fruit in pairs(fields) do
            xmlFile:setString(string.format("excluded.done(%d)#cat", j), cat)
            xmlFile:setString(string.format("excluded.done(%d)#field", j), fkey)
            xmlFile:setInt(string.format("excluded.done(%d)#fruit", j), fruit or 0)
            j = j + 1
        end
    end
    xmlFile:save()
    xmlFile:delete()
    dbg("[GoToNextField] Gespeichert: " .. i .. " ausgeschlossene, " .. j .. " erledigte Felder")
end

local function loadExcluded(missionInfo)
    if not missionInfo then return end
    if not missionInfo.savegameDirectory then
        dbg("[GoToNextField] Neuer Spielstand, noch kein Savegame-Ordner")
        return
    end
    local path = missionInfo.savegameDirectory .. "/GoToNextField_excluded.xml"
    local xmlFile = XMLFile.loadIfExists("GoToNextFieldEx", path)
    if not xmlFile then
        dbg("[GoToNextField] Keine Ausschlussliste gefunden (erster Start)")
        return
    end
    local i = 0
    while true do
        local key = xmlFile:getString(string.format("excluded.field(%d)#key", i))
        if not key then break end
        GoToNextField.excluded[key] = true
        i = i + 1
    end
    -- v2.7.16: "erledigt bis naechste Frucht"-Eintraege
    local j = 0
    while true do
        local cat = xmlFile:getString(string.format("excluded.done(%d)#cat", j))
        if not cat then break end
        local fkey  = xmlFile:getString(string.format("excluded.done(%d)#field", j))
        local fruit = xmlFile:getInt(string.format("excluded.done(%d)#fruit", j))
        if fkey and fruit then
            GoToNextField.doneByCat[cat] = GoToNextField.doneByCat[cat] or {}
            GoToNextField.doneByCat[cat][fkey] = fruit
        end
        j = j + 1
    end
    xmlFile:delete()
    dbg("[GoToNextField] Geladen: " .. i .. " ausgeschlossene, " .. j .. " erledigte Felder")
end

-- ============================================================
-- v2.8.0: Einstellungen global (modSettings) laden/speichern.
-- Getrennt vom Savegame -> gelten fuer ALLE Spielstaende dieses Spielers.
-- getUserProfileAppPath()/createFolder = Giants-Engine-Funktionen.
-- ============================================================
local function settingsPath()
    local ok, base = pcall(getUserProfileAppPath)
    if not ok or base == nil then return nil end
    local dir = base .. "modSettings/"
    pcall(createFolder, dir)
    dir = dir .. "FS25_GoToNextField/"
    pcall(createFolder, dir)
    return dir .. "settings.xml"
end

function GoToNextField.saveSettings()
    local path = settingsPath()
    if path == nil then return end
    local ok, xmlFile = pcall(XMLFile.create, "GTNFSettings", path, "settings")
    if not ok or not xmlFile then return end
    local s = GoToNextField.settings
    xmlFile:setInt("settings#nThreshold", math.floor((s.nThreshold or 80) + 0.5))
    xmlFile:setFloat("settings#limePh", s.limePh or 6.5)
    xmlFile:setFloat("settings#stonePct", s.stonePct or 0.1)
    xmlFile:setBool("settings#careWarnOn", s.careWarnOn ~= false)
    xmlFile:setBool("settings#mapLabels", s.mapLabels ~= false)
    xmlFile:save()
    xmlFile:delete()
end

local function loadSettings()
    local path = settingsPath()
    if path == nil then return end
    local xmlFile = XMLFile.loadIfExists("GTNFSettings", path)
    if not xmlFile then
        dbg("[GoToNextField] Keine Einstellungsdatei (Standardwerte)")
        return
    end
    local s = GoToNextField.settings
    s.nThreshold = xmlFile:getInt("settings#nThreshold")   or s.nThreshold
    s.limePh     = xmlFile:getFloat("settings#limePh")     or s.limePh
    s.stonePct   = xmlFile:getFloat("settings#stonePct")   or s.stonePct
    local cw     = xmlFile:getBool("settings#careWarnOn")
    if cw ~= nil then s.careWarnOn = cw end
    local ml     = xmlFile:getBool("settings#mapLabels")
    if ml ~= nil then s.mapLabels = ml end
    xmlFile:delete()
    dbg(string.format("[GoToNextField] Einstellungen geladen: N<%s pH<%s Steine>=%s%% Pflege[!]=%s",
        tostring(s.nThreshold), tostring(s.limePh), tostring(s.stonePct), tostring(s.careWarnOn)))
end

-- Hook: Speichern via FSCareerMissionInfo.saveToXMLFile
FSCareerMissionInfo.saveToXMLFile = Utils.appendedFunction(
    FSCareerMissionInfo.saveToXMLFile,
    function(missionInfo)
        saveExcluded(missionInfo)
    end
)

-- Hook: Laden via FSBaseMission.onFinishedLoading
FSBaseMission.onFinishedLoading = Utils.prependedFunction(
    FSBaseMission.onFinishedLoading,
    function(mission)
        if mission and mission.missionInfo then
            loadExcluded(mission.missionInfo)
            GoToNextField.excludedLoaded = true
        end
        loadSettings()   -- v2.8.0: globale Anzeige-Einstellungen laden
    end
)

-- ============================================================
-- Karten-Marker via MapHotspot mit implementiertem render()
-- VERIFIZIERT aus IngameMap.lua L804-839:
--   drawHotspot ruft hotspot:render(x, y, yRot, smallVersion) auf
--   hotspot braucht: getWorldPosition, getWorldRotation, getDimension,
--                    getIsPersistent, setScale, render
-- ============================================================
local FieldHotspot = {}
local FieldHotspot_mt = Class(FieldHotspot, MapHotspot)

function FieldHotspot.new(wx, wz, name)
    local self = MapHotspot.new(FieldHotspot_mt)
    self.width  = 0.028
    self.height = 0.013
    self.worldX = wx
    self.worldZ = wz
    self.fieldName = name or "?"
    self.r, self.g, self.b, self.a = 1.0, 0.85, 0.1, 1.0
    return self
end

function FieldHotspot:getCategory()       return MapHotspot.CATEGORY_FIELD end
function FieldHotspot:getName()           return string.format("#%s", self.fieldName) end
function FieldHotspot:getWorldPosition()  return self.worldX, self.worldZ end
function FieldHotspot:getWorldRotation()  return 0 end
function FieldHotspot:getDimension()      return self.width, self.height * 2 end
function FieldHotspot:getIsPersistent()   return false end
function FieldHotspot:setScale(s)         end
function FieldHotspot:setColor(r,g,b,a)   self.r,self.g,self.b,self.a = r,g,b,a or 1 end

function FieldHotspot:render(x, y, yRot, smallVersion)
    local w = self.width
    local h = self.height * 2
    local ry = y + h * 1.0
    local brd = 0.0004
    drawFilledRect(x,       ry,       w,         h,         0,      0,      0,      0.85)
    drawFilledRect(x + brd, ry + brd, w - brd*2, h - brd*2, self.r, self.g, self.b, 0.92)
    local textSize = h * 0.62
    local cx = x + w * 0.5
    local ty = ry + h * 0.18
    setTextBold(true)
    setTextAlignment(RenderText.ALIGN_CENTER)
    setTextColor(0, 0, 0, 1)
    renderText(cx, ty, textSize, "GoTo")
    setTextBold(false)
    setTextAlignment(RenderText.ALIGN_LEFT)
    setTextColor(1, 1, 1, 1)
end

local function createFieldHotspot(x, z, name)
    return FieldHotspot.new(x, z, name)
end

local function clearMapHotspots()
    for _, hs in ipairs(GoToNextField.mapHotspots) do
        if g_currentMission then
            g_currentMission:removeMapHotspot(hs)
        end
        hs:delete()
    end
    GoToNextField.mapHotspots = {}
end

local function updateMapHotspots(matches)
    GoToNextField._lastMatches = matches   -- merken, damit der Karten-Button sofort neu aufbauen kann
    clearMapHotspots()
    if not g_currentMission then return end
    if not GoToNextField.settings.mapLabels then return end   -- Labels ausgeblendet (Einstellung) -> keine Hotspots
    for _, m in ipairs(matches) do
        if not m.excluded then
            local fl = GoToNextField._lastFarmlands and GoToNextField._lastFarmlands[m.key]
            if fl and fl.field then
                local fx, fz = fl.field:getIndicatorPosition()
                local hs = createFieldHotspot(fx, fz, m.name)
                local c
                if m.matchesGiants and not m.matchesGoTo then c = GoToNextField.COLOR_GIANTS
                elseif m.matchesGoTo and not m.matchesGiants then c = GoToNextField.COLOR_GOTO
                else c = GoToNextField.COLOR_BOTH
                end
                hs:setColor(c[1], c[2], c[3], 1.0)
                g_currentMission:addMapHotspot(hs)
                table.insert(GoToNextField.mapHotspots, hs)
            end
        end
    end
end

-- ============================================================
-- Fahrzeug-Analyse
-- ============================================================
local function getControlledVehicle()
    if g_localPlayer then
        if g_localPlayer.controlledVehicle then return g_localPlayer.controlledVehicle end
        if g_localPlayer.getCurrentVehicle then
            local v = g_localPlayer:getCurrentVehicle()
            if v then return v end
        end
    end
    if g_currentMission then
        local v = g_currentMission.controlledVehicle
        if v then return v end
    end
    return nil
end

local function getAllObjects(vehicle, result)
    result = result or {}
    if vehicle == nil then return result end
    table.insert(result, vehicle)
    if vehicle.getAttachedImplements then
        local ok, impls = pcall(vehicle.getAttachedImplements, vehicle)
        if ok and impls then
            for _, impl in pairs(impls) do
                getAllObjects(impl.object, result)
            end
        end
    end
    return result
end

-- v2.7.17: Pflegereifen-Erkennung. Gibt true zurueck, wenn das Gespann
-- mindestens ein Rad hat, das Frucht zerstoert (= Rad mit WheelDestruction
-- und isCareWheel==false). Verifiziert am decompilierten Giants-Code:
--   Wheel.new -> self.destruction = WheelDestruction.new(self)
--   WheelDestruction:update -> doFruitDestruction = hasContact and not isCareWheel
--   Zugriff: obj.spec_wheels.wheels[i].destruction.isCareWheel
-- Raeder ohne .destruction (z.B. reine Raupenlaufwerke/Crawlers) zaehlen NICHT
-- als zerstoerend (haben keine WheelDestruction) -- exakt wie die Engine.
local function rigHasDestroyingWheel(vehicle)
    if vehicle == nil then return false end
    local objs = getAllObjects(vehicle)
    for _, obj in ipairs(objs) do
        local sw = obj.spec_wheels
        if sw and sw.wheels then
            for _, wheel in pairs(sw.wheels) do
                local d = wheel.destruction
                if d ~= nil and not d.isCareWheel then
                    return true
                end
            end
        end
    end
    return false
end

local function getWATviaWorkAreas(obj)
    if obj == nil or obj.getWorkAreas == nil then return nil end
    local ok, areas = pcall(obj.getWorkAreas, obj)
    if ok and areas then
        for _, wa in pairs(areas) do
            if wa.type then return wa.type end
        end
    end
    return nil
end

-- Prioritätsliste: spezifischere Geräte zuerst (SowingMachine vor Sprayer!)
local SPEC_WAT_PRIORITY = {
    "sowingMachine", "plow", "cultivator", "cutter", "mower",
    "windrower", "baler", "tedder", "roller", "mulcher",
    "stonePicker", "weeder", "sprayer",
}
local SPEC_TO_WAT = {
    sprayer="SPRAYER", weeder="WEEDER", sowingMachine="SOWINGMACHINE",
    plow="PLOW", cultivator="CULTIVATOR", mower="MOWER", cutter="CUTTER",
    windrower="WINDROWER", baler="BALER", tedder="TEDDER", roller="ROLLER",
    mulcher="MULCHER", stonePicker="STONEPICKER",
}

local function getWATviaSpecs(obj)
    if obj == nil then return nil end
    for _, specName in ipairs(SPEC_WAT_PRIORITY) do
        if obj["spec_"..specName] then
            local wat = WorkAreaType[SPEC_TO_WAT[specName]]
            if wat then return wat end
        end
    end
    return nil
end

local function analyzeVehicle(vehicle)
    local info = {
        wat = nil,
        fruitTypeIndices = nil,   -- erlaubte Früchte (nil=alle)
        allowsForage = false,     -- Gras/Silage erlaubt (Cutter)
        isHoeWeeder = false,      -- Hacke (true) oder Striegel (false)
        isGrasslandWeeder = false, -- Grünlandstriegel (true)
        fillType = nil,           -- geladener FillType (Sprayer)
        supportedFillTypes = nil, -- Baler/Windrower erlaubte FillTypes
        isBaleLoader = false,     -- Ballenladewagen/-sammler erkannt
        autoloadState = nil,      -- nil=n/a, "disabled"=ballenfaehig aber Werkstatt-Schalter aus (v2.7.12: "notConfigured" entfernt -- war reiner Lärm auf Trucks/Kipper/Holz)
    }

    local allObjs = getAllObjects(vehicle)

    -- BaleLoader-Erkennung (eigener, unabhaengiger Check, kein WorkAreaType)
    -- Bug bis v2.7.0: wurde nirgends gesetzt, BaleLoader-Zweig war toter Code
    -- Ab v2.6.64: zusaetzlich Universal Autoload (UAL, loki79uk) erkennen --
    -- verifiziert gegen echten UAL-Sourcecode (github.com/loki79uk/FS25_UniversalAutoload):
    -- Feldname spec_universalAutoload (nicht namespaced trotz spec_%s.universalAutoload
    -- in der Definition -- im ganzen UAL-Code einheitlich als self.spec_universalAutoload
    -- verwendet). spec.baleCollectionActive bewusst NICHT geprueft -- das ist nur eine
    -- Momentaufnahme (wird in setAutoCollectionMode() aus dem gerade Erkannten gesetzt,
    -- nicht aus einer festen Fahrzeug-Konfiguration), waere als Gate unzuverlaessig.
    -- v2.7.12: GANZE Kette scannen, KEIN frueher break mehr. Grund (per gsGotoBaleDump
    -- 20.07. verifiziert): Zugmaschinen (MAN TGX etc.) tragen selbst spec_universalAutoload
    -- mit isAutoloadAvailable=false und verdeckten beim alten "break beim ersten UAL-Objekt"
    -- den echten Haenger dahinter -> falsches "nicht konfiguriert".
    -- Regel "zeig was das Geraet kann": Ballenlader = Basisspiel-spec_baleLoader ODER
    -- echter UAL-Autoloader (isAutoloadAvailable=true) der KEIN reiner Holztransporter
    -- (isLogTrailer) ist. Multi-Trailer (Krone/Farmtech, alle Typ-Flags false bzw.
    -- isBaleTrailer) koennen Ballen -> zeigen. Holz (isLogTrailer), Bulk-Kipper
    -- (isAutoloadAvailable=false, nur hasFillVolume) und Zugmaschinen fallen raus.
    local sawDisabledBaleCapable = false
    for _, obj in ipairs(allObjs) do
        if obj.spec_baleLoader then
            info.isBaleLoader = true
            break    -- echter Basisspiel-Ballenlader gewinnt sofort
        elseif obj.spec_universalAutoload then
            local spec = obj.spec_universalAutoload
            -- nur echte Objekt-Autoloader, die keine reinen Holztransporter sind
            if spec.isAutoloadAvailable and not spec.isLogTrailer then
                if not spec.autoloadDisabled then
                    info.isBaleLoader = true
                    break    -- aktiver, ballenfaehiger Autoloader gewinnt
                else
                    sawDisabledBaleCapable = true
                    -- NICHT abbrechen: weiter hinten koennte ein aktiver Loader haengen
                end
            end
            -- isAutoloadAvailable=false (Bulk/Truck) oder isLogTrailer (Holz): ignorieren
        end
    end
    if not info.isBaleLoader and sawDisabledBaleCapable then
        info.autoloadState = "disabled"    -- ballenfaehig, aber in der Werkstatt ausgeschaltet
    end


    for _, obj in ipairs(allObjs) do
        if not info.wat then
            -- Fahrzeug selbst (erstes Objekt) nur als Selbstfahrer wenn es WorkAreas hat
            -- Verhindert dass LKW/Traktor ohne Arbeitsgerät als Walze etc. erkannt wird
            local isMainVehicle = (obj == vehicle)
            local wat
            if isMainVehicle and #allObjs > 1 then
                -- Hat Anhänge: Fahrzeug selbst nur via WorkAreas prüfen (nicht Specs)
                -- Verhindert dass Traktor-Specs (z.B. Roller-Mod) fälschlich greifen
                wat = getWATviaWorkAreas(obj)
            else
                wat = getWATviaWorkAreas(obj) or getWATviaSpecs(obj)
            end
            if wat then
                info.wat = wat

                -- CUTTER: fruitTypeIndices + allowsForageGrowthState
                if wat == WorkAreaType.CUTTER then
                    local spec = obj.spec_cutter
                    if spec then
                        info.fruitTypeIndices = spec.fruitTypeIndices
                        info.allowsForage = spec.allowsForageGrowthState == true
                    end

                -- MOWER: erlaubte Früchte aus fruitTypeConverters-Keys
                -- Quelle: Mower.lua L155-166
                elseif wat == WorkAreaType.MOWER then
                    local spec = obj.spec_mower
                    if spec and spec.fruitTypeConverters then
                        local indices = {}
                        for fruitIdx in pairs(spec.fruitTypeConverters) do
                            table.insert(indices, fruitIdx)
                        end
                        if #indices > 0 then info.fruitTypeIndices = indices end
                    end

                -- WEEDER: Giants konvertiert XML isHoe="true" zu spec_weeder.isHoeWeeder=true
                -- isGrasslandWeeder=true = Striegel für Grasland
                elseif wat == WorkAreaType.WEEDER then
                    local spec = obj.spec_weeder
                    info.isHoeWeeder = spec ~= nil and spec.isHoeWeeder == true
                    info.isGrasslandWeeder = spec ~= nil and spec.isGrasslandWeeder == true

                -- SOWINGMACHINE: spec.seeds enthält säbare FruitTypes
                -- Quelle: SowingMachine.lua L184-186
                elseif wat == WorkAreaType.SOWINGMACHINE then
                    local spec = obj.spec_sowingMachine
                    if spec and spec.seeds and #spec.seeds > 0 then
                        info.fruitTypeIndices = spec.seeds
                    end

                -- BALER: supportedFillTypes aus FillUnit
                -- Quelle: Baler.lua L684-685
                elseif wat == WorkAreaType.BALER then
                    local spec = obj.spec_baler
                    if spec and obj.getFillUnitSupportedFillTypes then
                        local ok2, fts = pcall(obj.getFillUnitSupportedFillTypes, obj, spec.fillUnitIndex)
                        if ok2 and fts then
                            info.supportedFillTypes = fts
                        end
                    end

                -- WINDROWER: spec.supportedFillTypes
                -- Quelle: Windrower.lua L142
                elseif wat == WorkAreaType.WINDROWER then
                    local spec = obj.spec_windrower
                    if spec and spec.supportedFillTypes then
                        info.supportedFillTypes = spec.supportedFillTypes
                    end

                -- ROLLER: isSoilRoller (Ackerbau) vs isGrassRoller (Gras)
                -- Quelle: Roller.lua L111-125
                elseif wat == WorkAreaType.ROLLER then
                    local spec = obj.spec_roller
                    if spec then
                        info.isGrassRoller = spec.isGrassRoller == true
                        info.isSoilRoller  = spec.isSoilRoller ~= false
                        if spec.grassFruitTypes then
                            info.fruitTypeIndices = spec.grassFruitTypes
                        end
                    end
                end
            end
        end
    end

    -- Sprayer FillType: erster Arbeits-FillType (kein Diesel/AdBlue/Öl/Kraftstoff)
    -- Fahrzeug-Betriebsstoffe überspringen, auch bei Selbstfahrern
    local function isVehicleFuel(ft)
        if ft == nil then return true end
        -- Bekannte Kraftstoff/Betriebs-Indizes direkt prüfen
        if FillType.DIESEL      and ft == FillType.DIESEL      then return true end
        if FillType.DEF         and ft == FillType.DEF         then return true end
        if FillType.ELECTRIC    and ft == FillType.ELECTRIC    then return true end
        if FillType.METHANE     and ft == FillType.METHANE     then return true end
        if FillType.AIR         and ft == FillType.AIR         then return true end
        -- Name-Fallback für Mod-FillTypes
        local ftObj = g_fillTypeManager and g_fillTypeManager:getFillTypeByIndex(ft)
        if ftObj and ftObj.name then
            local n = ftObj.name:upper()
            if n == "DIESEL" or n == "DEF" or n == "ELECTRIC"
            or n == "METHANE" or n == "AIR" or n:find("OIL") then
                return true
            end
        end
        return false
    end
    for _, obj in ipairs(allObjs) do
        if obj.getFillUnits then
            local ok, units = pcall(obj.getFillUnits, obj)
            if ok and units then
                for _, fu in pairs(units) do
                    local ft = obj:getFillUnitFillType(fu.fillUnitIndex)
                    if ft and ft ~= FillType.UNKNOWN and not isVehicleFuel(ft) then
                        info.fillType = ft
                        break
                    end
                end
            end
        end
        if info.fillType then break end
    end

    return info
end

-- ============================================================
-- Feld-Logik
-- ============================================================
local function fruitIsAllowed(fruitIdx, fruitTypeIndices)
    if fruitTypeIndices == nil then return true end
    if fruitIdx == nil or fruitIdx == FruitType.UNKNOWN then return false end
    for _, fi in ipairs(fruitTypeIndices) do
        if fi == fruitIdx then return true end
    end
    return false
end

local function isHarvestReady(groundType, fruitIdx, growthState, fruitTypeIndices, allowsForage)
    if not fruitIsAllowed(fruitIdx, fruitTypeIndices) then return false end
    if groundType == FieldGroundType.HARVEST_READY
    or groundType == FieldGroundType.HARVEST_READY_OTHER then return true end
    if fruitIdx == nil or fruitIdx == FruitType.UNKNOWN then return false end
    if growthState == nil then return false end
    local ft = g_fruitTypeManager:getFruitTypeByIndex(fruitIdx)
    if ft == nil then return false end
    if ft.isGrass and not allowsForage then return false end
    return growthState >= ft.minHarvestingGrowthState
        and growthState <= ft.maxHarvestingGrowthState
end

local function hasCrop(groundType, fruitIdx)
    return fruitIdx ~= nil and fruitIdx ~= FruitType.UNKNOWN
        and groundType ~= FieldGroundType.NONE
        and groundType ~= FieldGroundType.STUBBLE_TILLAGE
        and groundType ~= FieldGroundType.CULTIVATED
        and groundType ~= FieldGroundType.SEEDBED
        and groundType ~= FieldGroundType.ROLLED_SEEDBED
        and groundType ~= FieldGroundType.PLOWED
end

-- weedState 1-6 = aktiv, 7-9 = vertrocknet (Quelle: EasyDevControls withered-Strings)
local function hasActiveWeed(weedState)
    return weedState ~= nil and weedState >= 1 and weedState <= 6
end

-- v2.7.19: Striegel/Hacke entfernt Unkraut nur, wo die Frucht jung genug ist.
-- Verifiziert am decompilierten Giants-Code (FSDensityMapUtil.updateWeederArea):
--   fruitStateFilter BETWEEN 0..maxWeederState (bzw. maxWeederHoeState bei Hacke)
--   ODER == desc.cutState. Werte live pro Frucht (per gtnfFieldDump belegt, 25.07.:
--   Kartoffel max=0/hoe=3 -> normaler Striegel gar nicht; Soja max=4/hoe=2; Baumwolle
--   max=2/hoe=2). maxWeederState == nil -> nicht striegelbar.
local function weederUsableAtGrowth(fruitIdx, growthState, isHoe)
    if fruitIdx == nil or fruitIdx == FruitType.UNKNOWN then return false end
    local d = g_fruitTypeManager and g_fruitTypeManager:getFruitTypeByIndex(fruitIdx)
    if d == nil then return true end   -- im Zweifel zeigen, nicht faelschlich unterdruecken
    local maxW
    if isHoe then maxW = d.maxWeederHoeState else maxW = d.maxWeederState end
    if maxW == nil then return false end   -- keine Striegel-Grenze -> Frucht nicht striegelbar
    if growthState ~= nil then
        if growthState >= 0 and growthState <= maxW then return true end
        if d.cutState ~= nil and growthState == d.cutState then return true end
    end
    return false
end

local function isLime(fillType)
    if fillType == nil then return false end
    if FillType.LIME and fillType == FillType.LIME then return true end
    local ft = g_fillTypeManager:getFillTypeByIndex(fillType)
    if ft and ft.name then
        local n = ft.name:upper()
        return n:find("LIME") ~= nil or n:find("KALK") ~= nil
    end
    return false
end

local function isHerbicide(fillType)
    if fillType == nil then return true end
    if FillType.HERBICIDE and fillType == FillType.HERBICIDE then return true end
    local ft = g_fillTypeManager:getFillTypeByIndex(fillType)
    if ft and ft.name then
        local n = ft.name:upper()
        return n:find("HERBICIDE") ~= nil or n:find("HERBIZID") ~= nil
    end
    return false
end

local function isFertilizer(fillType)
    if fillType == nil then return true end
    if FillType.FERTILIZER and fillType == FillType.FERTILIZER then return true end
    if FillType.MANURE and fillType == FillType.MANURE then return true end
    if FillType.LIQUIDMANURE and fillType == FillType.LIQUIDMANURE then return true end
    if FillType.DIGESTATE and fillType == FillType.DIGESTATE then return true end
    local ft = g_fillTypeManager:getFillTypeByIndex(fillType)
    if ft and ft.name then
        local n = ft.name:upper()
        return n:find("FERTILIZER") ~= nil or n:find("MANURE") ~= nil
            or n:find("DIGESTATE") ~= nil or n:find("DUNG") ~= nil
    end
    return false
end

-- Schwad vorhanden? (Tedder/Baler/Windrower)
local function hasSwath(state, groundType, supportedFillTypes)
    -- GRASS_CUT als groundType
    if groundType == FieldGroundType.GRASS_CUT then return true end
    return false
end

-- Gibt zwei Werte zurück: matchesGiants, matchesGoTo
-- "Giants" = 1:1 Engine-Flag (z.B. rollerLevel==1), wie es auch auf der Bodenbeschaffenheits-Karte
--            angezeigt wird.
-- "GoTo"   = unsere verfeinerte Logik (kann strenger ODER lockerer sein als Giants).
-- Für die meisten WorkAreaTypes sind beide Werte identisch (== die bisherige Logik).
-- ============================================================
-- Precision Farming pH-Integration (optional, sicher via pcall)
-- PF exposed: FS25_precisionFarming._G.g_precisionFarming.phMap
-- phMap hat getPhValueAt(x, z) → gibt pH-Float zurück (z.B. 6.375)
-- pH < 6.5 = Feld braucht Kalk laut PF
-- ============================================================
local LIME_PH_THRESHOLD = 6.5  -- PF-Schwellenwert (rot/orange auf Karte)

local _pfDebugDone3 = false
local _pfPhFieldCache = {}  -- fieldKey -> realValue (gecacht je Feld, da Modifier-Aufbau teuer ist)

-- Flächendeckendes Sampling über die gesamte Feldfläche, statt nur einen Einzelpunkt
-- abzufragen. Verifiziertes Muster aus FarmlandOverview Extended (FieldDlgFrame.lua):
--   DensityMapModifier.new(mapId, firstChannel, numChannels, g_terrainNode)
--   field:getDensityMapPolygon():applyToModifier(modifier)
--   DensityMapFilter.new(modifier):setValueCompareParams(EQUAL, value)
--   modifier:executeGet(filter) -> area, totalArea
-- Für PF: mapId = soilMap.bitVectorMap (Handle), firstChannel/numChannels von pHMap.
local function getPFPhForField(field, fieldKey)
    if _pfPhFieldCache[fieldKey] ~= nil then
        return _pfPhFieldCache[fieldKey]
    end
    local ok, result = pcall(function()
        local pf = FS25_precisionFarming and FS25_precisionFarming._G
            and FS25_precisionFarming._G.g_precisionFarming
        if pf == nil then return nil end
        local phMap = pf.pHMap
        if phMap == nil then return nil end

        -- WICHTIG (verifiziert v2.6.46): phMap.soilMap.bitVectorMap zeigt auf die
        -- BODENTYP-Karte (precisionFarming_soilMap.grle, nur 3 Kanaele) - falsche Datei!
        -- Die echte pH-Karte ist direkt auf phMap selbst: phMap.bitVectorMap
        -- (Datei: valueMap.grle), passend zu phMap.numChannels=5.
        local mapId = phMap.bitVectorMap
        local firstChannel = phMap.firstChannel or 0
        local numChannels  = phMap.numChannels
        if type(mapId) ~= "number" or type(numChannels) ~= "number" then
            return nil
        end
        if DensityMapModifier == nil or DensityMapFilter == nil then return nil end

        local poly = field.getDensityMapPolygon and field:getDensityMapPolygon()
        if poly == nil then return nil end

        local modifier = DensityMapModifier.new(mapId, firstChannel, numChannels, g_terrainNode)
        poly:applyToModifier(modifier)

        local maxState = (2 ^ numChannels) - 1
        local bestState, bestArea, totalArea = nil, -1, nil

        for state = 0, maxState do
            local pHValues = phMap.pHValues
            if pHValues and pHValues[state] then
                local filter = DensityMapFilter.new(modifier)
                filter:setValueCompareParams(DensityValueCompareType.EQUAL, state)
                local _, area, total = modifier:executeGet(filter)
                totalArea = total or totalArea
                if area and area > bestArea then
                    bestArea = area
                    bestState = state
                end
            end
        end

        if bestState == nil then return nil end
        local entry = phMap.pHValues and phMap.pHValues[bestState]
        if entry and type(entry) == "table" and entry.realValue then
            return entry.realValue
        end
        return nil
    end)
    local val = (ok and type(result) == "number" and result > 0) and result or nil
    if not ok then
        _pfErrCount = (_pfErrCount or 0) + 1
        if _pfErrCount <= 20 then
            print("[GoToNextField] PF-pH Fehler fuer " .. tostring(fieldKey) .. ": " .. tostring(result))
        end
    end
    _pfPhFieldCache[fieldKey] = val
    return val
end

local _pfNFieldCache = {}  -- fieldKey -> kg/ha N (gecacht)
local _stoneFieldCache = {}  -- fieldKey -> Steinbedeckung % (gecacht)
local STONE_THRESHOLD_PCT = 0.1  -- Felder mit mehr als 0.1% Steinbedeckung anzeigen

local function getStonesCoveragePct(field, fieldKey)
    -- Verifiziert aus FarmlandOverview Extended FieldDlgFrame.lua L14-62:
    --   g_currentMission.stoneSystem:getDensityMapData() -> mapId, firstChannel, numChannels
    --   States: 1=keine, 2=klein, 3=mittel, 4=groß, >4=aufgesammelt
    --   Steinbedeckung = (area2 + area3 + area4) / totalArea * 100
    if _stoneFieldCache[fieldKey] ~= nil then
        return _stoneFieldCache[fieldKey]
    end
    local ok, result = pcall(function()
        local stoneSystem = g_currentMission and g_currentMission.stoneSystem
        if stoneSystem == nil then
            dbg("[GoToNextField] Steine: stoneSystem=nil, Map hat keine Steine")
            return nil
        end

        local mapId, firstChannel, numChannels = stoneSystem:getDensityMapData()
        if not _stoneDebugDone then
            _stoneDebugDone = true
            dbg(string.format("[GoToNextField] Steine: mapId=%s firstChannel=%s numChannels=%s feld=%s",
                tostring(mapId), tostring(firstChannel), tostring(numChannels), tostring(fieldKey)))
        end
        if mapId == nil then return nil end
        if DensityMapModifier == nil or DensityMapFilter == nil then return nil end

        local poly = field.getDensityMapPolygon and field:getDensityMapPolygon()
        if poly == nil then return nil end

        local modifier = DensityMapModifier.new(mapId, firstChannel, numChannels, g_terrainNode)
        poly:applyToModifier(modifier)

        -- Gesamtfläche via State 0 (kein setValueCompare -> matcht alle States -> gibt totalArea)
        local filterAll = DensityMapFilter.new(modifier)
        local _, _, totalArea = modifier:executeGet(filterAll)
        if totalArea == nil or totalArea == 0 then return nil end

        -- Alle States einmalig loggen um richtige Stone-States für diese Map zu finden
        if not _stoneStatesDumped then
            _stoneStatesDumped = true
            local maxState = (2 ^ numChannels) - 1
            dbg("[GoToNextField] Steine States Dump (totalArea=" .. tostring(totalArea) .. "):")
            for s = 0, maxState do
                local f = DensityMapFilter.new(modifier)
                f:setValueCompareParams(DensityValueCompareType.EQUAL, s)
                local _, a = modifier:executeGet(f)
                if a and a > 0 then
                    dbg("[GoToNextField]   state=" .. s .. " area=" .. tostring(a))
                end
            end
        end

        local filterEq2 = DensityMapFilter.new(modifier)
        filterEq2:setValueCompareParams(DensityValueCompareType.EQUAL, 2)
        local _, area2 = modifier:executeGet(filterEq2)

        local filterEq3 = DensityMapFilter.new(modifier)
        filterEq3:setValueCompareParams(DensityValueCompareType.EQUAL, 3)
        local _, area3 = modifier:executeGet(filterEq3)

        local filterEq4 = DensityMapFilter.new(modifier)
        filterEq4:setValueCompareParams(DensityValueCompareType.EQUAL, 4)
        local _, area4 = modifier:executeGet(filterEq4)

        local stoneArea = (area2 or 0) + (area3 or 0) + (area4 or 0)
        return (stoneArea / totalArea) * 100
    end)
    local val = (ok and type(result) == "number") and result or nil
    if not _stoneResultDone and val ~= nil then
        _stoneResultDone = true
        print(string.format("[GoToNextField] Steine: feld=%s pct=%.3f%% (threshold=%.1f%%)",
            tostring(fieldKey), val, STONE_THRESHOLD_PCT))
    end
    _stoneFieldCache[fieldKey] = val
    return val
end
local NITROGEN_THRESHOLD_KGHA = 80  -- Felder mit weniger als 80 kg/ha N werden angezeigt (entspricht orange auf PF N-Karte)

local function getPFNitrogenForField(field, fieldKey)
    if _pfNFieldCache[fieldKey] ~= nil then
        return _pfNFieldCache[fieldKey]
    end
    local ok, result = pcall(function()
        local pf = FS25_precisionFarming and FS25_precisionFarming._G
            and FS25_precisionFarming._G.g_precisionFarming
        if pf == nil then return nil end
        local nMap = pf.nitrogenMap
        if nMap == nil then return nil end

        -- Verifiziert (v2.6.46): nMap.bitVectorMap = eigene pH-Karte (filename=valueMap.grle)
        -- nMap.numChannels=6, nMap.amountPerState=5 (kg/ha pro State)
        -- maxValue=45 (max State fuer Werte bis 225 kg/ha)
        local mapId = nMap.bitVectorMap
        local firstChannel = nMap.firstChannel or 0
        local numChannels  = nMap.numChannels
        local amountPerState = nMap.amountPerState or 5

        if type(mapId) ~= "number" or type(numChannels) ~= "number" then return nil end
        if DensityMapModifier == nil or DensityMapFilter == nil then return nil end

        local poly = field.getDensityMapPolygon and field:getDensityMapPolygon()
        if poly == nil then return nil end

        local modifier = DensityMapModifier.new(mapId, firstChannel, numChannels, g_terrainNode)
        poly:applyToModifier(modifier)

        local maxState = nMap.maxValue or ((2 ^ numChannels) - 1)
        local bestState, bestArea = nil, -1

        for state = 0, maxState do
            local filter = DensityMapFilter.new(modifier)
            filter:setValueCompareParams(DensityValueCompareType.EQUAL, state)
            local _, area = modifier:executeGet(filter)
            if area and area > bestArea then
                bestArea = area
                bestState = state
            end
        end

        if bestState == nil then return nil end
        return bestState * amountPerState  -- kg/ha N
    end)
    local val = (ok and type(result) == "number") and result or nil
    _pfNFieldCache[fieldKey] = val
    return val
end



local function fieldMatches(state, groundType, fruitIdx, growthState, info, fx, fz, field, fieldKey)
    local wat = info.wat

    if wat == WorkAreaType.PLOW or wat == WorkAreaType.PLOWSHARE then
        local m = state.plowLevel == 0
            and (groundType == FieldGroundType.NONE
              or groundType == FieldGroundType.STUBBLE_TILLAGE)
        return m, m

    elseif wat == WorkAreaType.CULTIVATOR then
        -- STUBBLE_TILLAGE nur wenn noch nicht gepflügt (plowLevel==0)
        local m
        if groundType == FieldGroundType.STUBBLE_TILLAGE then
            m = state.plowLevel == 0
        else
            m = groundType == FieldGroundType.PLOWED
             or groundType == FieldGroundType.NONE
        end
        return m, m

    elseif wat == WorkAreaType.SOWINGMACHINE then
        -- Nur Felder wo Frucht säbar ist (spec.seeds)
        local noFruit = fruitIdx == nil or fruitIdx == FruitType.UNKNOWN
        -- STUBBLE_TILLAGE erlaubt: FS25-Helfer akzeptiert Direktsaat auf Stoppeln
        local m = (groundType == FieldGroundType.CULTIVATED
             or groundType == FieldGroundType.SEEDBED
             or groundType == FieldGroundType.ROLLED_SEEDBED
             or groundType == FieldGroundType.PLOWED
             or groundType == FieldGroundType.STUBBLE_TILLAGE)
            and noFruit
        return m, m

    elseif wat == WorkAreaType.SPRAYER then
        local mGiants, mGoTo
        if isLime(info.fillType) then
            local pfPh = (field ~= nil and fieldKey ~= nil) and getPFPhForField(field, fieldKey) or nil
            local pHschlecht
            if pfPh ~= nil then
                pHschlecht = pfPh < GoToNextField.settings.limePh
            else
                pHschlecht = (state.limeLevel ~= nil and state.limeLevel == 0)
            end
            -- GoTo: pH schlecht (Vorausplanung, auch auf Bewuchs)
            mGoTo = pHschlecht
            -- Giants: pH schlecht UND kein Bewuchs (verifiziert: FS25 erlaubt Kalk nur auf freiem Feld)
            mGiants = pHschlecht and not hasCrop(groundType, fruitIdx)
        elseif isHerbicide(info.fillType) then
            local m = hasActiveWeed(state.weedState) and hasCrop(groundType, fruitIdx)
            mGiants, mGoTo = m, m
        elseif isFertilizer(info.fillType) then
            local nKgHa = (field ~= nil and fieldKey ~= nil) and getPFNitrogenForField(field, fieldKey) or nil
            local nNiedrig
            if nKgHa ~= nil then
                nNiedrig = nKgHa < GoToNextField.settings.nThreshold
            else
                nNiedrig = state.sprayLevel == 0
            end
            -- GoTo: N niedrig (auch ohne Bewuchs — Vorausplanung)
            mGoTo = nNiedrig
            -- Giants: N niedrig UND Kultur vorhanden
            mGiants = nNiedrig and hasCrop(groundType, fruitIdx)
        else
            local m = (hasActiveWeed(state.weedState) and hasCrop(groundType, fruitIdx))
                   or (state.sprayLevel == 0 and hasCrop(groundType, fruitIdx))
            mGiants, mGoTo = m, m
        end
        return mGiants, mGoTo

    elseif wat == WorkAreaType.WEEDER then
        -- isHoeWeeder=true: Hacke (weedState 1-6, alle aktiven)
        -- isGrasslandWeeder=true / Standard Striegel: weedState 1-2
        -- Verifiziert aus Debug-Log: spec_weeder.isHoeWeeder, spec_weeder.isGrasslandWeeder
        -- v2.7.19: ZUSAETZLICH Wachstumsstufen-Filter (weederUsableAtGrowth) --
        -- Striegel/Hacke wirkt nur, solange die Frucht jung genug ist
        -- (growthState <= maxWeederState / maxWeederHoeState bzw. == cutState).
        -- Fixt z.B. Kartoffel + normaler Striegel (max=0) und Baumwolle ab Stufe 3.
        local m = false
        if hasActiveWeed(state.weedState) and hasCrop(groundType, fruitIdx) then
            local weedOK
            if info.isHoeWeeder then
                weedOK = state.weedState <= 6
            else
                weedOK = state.weedState <= 2   -- Standard- + Gruenlandstriegel
            end
            if weedOK then
                m = weederUsableAtGrowth(fruitIdx, growthState, info.isHoeWeeder)
            end
        end
        return m, m

    elseif wat == WorkAreaType.MOWER then
        -- fruitTypeIndices aus fruitTypeConverters-Keys (Quelle: Mower.lua L155)
        local m
        if not fruitIsAllowed(fruitIdx, info.fruitTypeIndices) then
            m = false
        else
            local ft = g_fruitTypeManager:getFruitTypeByIndex(fruitIdx)
            if ft == nil then
                m = false
            else
                m = growthState ~= nil
                    and growthState >= ft.minHarvestingGrowthState
                    and growthState <= ft.maxHarvestingGrowthState
            end
        end
        return m, m

    elseif wat == WorkAreaType.CUTTER then
        local m = isHarvestReady(groundType, fruitIdx, growthState,
            info.fruitTypeIndices, info.allowsForage)
        return m, m

    elseif wat == WorkAreaType.WINDROWER then
        -- Giants: nur GRASS_CUT (Gras-Schwad, Giants-KI erkennt das sicher)
        -- GoTo: zusätzlich Stroh auf STUBBLE_TILLAGE (Giants-KI erkennt das evtl. nicht)
        -- NICHT isHarvestReady — Schwader erntet nicht, schwaded nur Gemähtes/Stroh
        local mGiants = groundType == FieldGroundType.GRASS_CUT
        local mGoTo   = hasSwath(state, groundType, info.supportedFillTypes, fruitIdx)
        return mGiants, mGoTo

    elseif wat == WorkAreaType.TEDDER then
        -- Tedder: arbeitet auf GRASS_WINDROW Schwad (Quelle: Tedder.lua L139)
        local m = groundType == FieldGroundType.GRASS_CUT
        return m, m

    elseif wat == WorkAreaType.BALER then
        -- Baler: Schwad vorhanden (Quelle: Baler.lua L684)
        local m = groundType == FieldGroundType.GRASS_CUT
        return m, m

    elseif wat == WorkAreaType.ROLLER then
        -- v2.8.3: GRUENLANDWALZE ist eine EIGENE Mechanik (nur Giants-Zweig, wir haben
        -- keine verfeinerte GoTo-Logik dafuer). Verifiziert an
        -- FSDensityMapUtil.updateGrassRollerArea: rollt ETABLIERTES Gras/Wiese in
        -- growthState 2..cutState (NICHT frisch gesaet!), nutzt KEIN rollerLevel, und
        -- setzt Gras auf rolledCutState (daher der "eine Stufe zurueck"-Effekt aus den
        -- Erzaehlungen). Deshalb hier VOR dem rollerLevel-Gate, nur mGiants.
        if info.isGrassRoller and not info.isSoilRoller then
            local mG = false
            if fruitIdx ~= nil and fruitIdx ~= FruitType.UNKNOWN and growthState ~= nil
               and growthState >= 2 and fruitIsAllowed(fruitIdx, info.fruitTypeIndices) then
                local ft  = g_fruitTypeManager:getFruitTypeByIndex(fruitIdx)
                local cut = (ft and ft.cutState) or growthState
                if growthState <= cut then mG = true end
            end
            return mG, false
        end

        -- SAAT-/ACKERWALZE (bewusst unveraendert -- die zwei Farben sind das Feature):
        -- Giants: rollerLevel-Sicht (auch gs>1, = Bodenbeschaffenheits-Karte),
        --         fruitType.needsRolling = ob die Frucht ueberhaupt gewalzt werden muss.
        -- GoTo:   nur frisch gesaet (growthState<=1) UND echte Kultur vorhanden
        --         (freier Boden zaehlt bewusst NICHT -- dort walzt man nicht).
        -- rollerLevel > 0 = noch zu walzen (Rollen setzt auf 0, verifiziert
        -- updateRollerArea: addExecuteSetWithStats("rolled", 0, ...)).
        if state.rollerLevel ~= 1 then return false, false end

        local matchesGiants
        if info.isGrassRoller and not info.isSoilRoller then
            -- Reine Graswalze: nur Gras/Wiese
            matchesGiants = fruitIsAllowed(fruitIdx, info.fruitTypeIndices)
        else
            -- Ackerwalze: nur wenn Frucht Walzen braucht
            if fruitIdx == nil or fruitIdx == FruitType.UNKNOWN then
                matchesGiants = true  -- kein Bewuchs = walzbar laut Engine
            else
                local ft = g_fruitTypeManager:getFruitTypeByIndex(fruitIdx)
                if ft and ft.needsRolling == false then
                    matchesGiants = false
                else
                    matchesGiants = true
                end
            end
        end

        -- GoTo-Logik: nur frisch gesät, echte Kultur vorhanden
        local matchesGoTo = false
        if fruitIdx ~= nil and fruitIdx ~= FruitType.UNKNOWN and growthState ~= nil and growthState <= 1 then
            if info.isGrassRoller and not info.isSoilRoller then
                matchesGoTo = fruitIsAllowed(fruitIdx, info.fruitTypeIndices)
            else
                local ft = g_fruitTypeManager:getFruitTypeByIndex(fruitIdx)
                if ft and ft.needsRolling == false then
                    matchesGoTo = false
                else
                    matchesGoTo = true
                end
            end
        end

        return matchesGiants, matchesGoTo

    elseif wat == WorkAreaType.MULCHER then
        -- Mulcher: nach Ernte oder Stoppelbearbeitung nötig
        -- Quelle: Mulcher.lua L137-142 (isCultivationAllowed + mulchedState)
        -- NICHT auf wachsendem Gras (3/4) - nur nach tatsächlicher Ernte
        -- Nur auf Stoppelfeld (nach Getreideernte), noch nicht gepflügt
        local m = state.stubbleShredLevel == 0
            and state.plowLevel == 0
            and groundType == FieldGroundType.STUBBLE_TILLAGE
        return m, m

    elseif wat == WorkAreaType.STONEPICKER then
        -- Steine: flächenbasiert via stoneSystem:getDensityMapData() (verifiziert FarmlandOverview)
        -- States 2/3/4 = kleine/mittlere/große Steine; >STONE_THRESHOLD_PCT% Bedeckung = zeigen
        local pct = getStonesCoveragePct(field, fieldKey)
        local m
        if pct ~= nil then
            m = pct >= GoToNextField.settings.stonePct
        else
            -- Fallback: Vanilla stoneLevel
            m = state.stoneLevel ~= nil and state.stoneLevel > 0
        end
        return m, m
    end

    return false, false
end

-- Sprachunabhaengiger Kategorie-Schluessel (fuer interne Vergleiche/Sortierlogik!)
-- NIEMALS den uebersetzten Anzeige-Text fuer Vergleiche nutzen, siehe getLabelText()
local function getCategoryKey(info)
    local wat = info.wat
    if wat == WorkAreaType.PLOW or wat == WorkAreaType.PLOWSHARE then return "plow"
    elseif wat == WorkAreaType.CULTIVATOR then return "cultivator"
    elseif wat == WorkAreaType.SOWINGMACHINE then return "sowing"
    elseif wat == WorkAreaType.SPRAYER then
        if isLime(info.fillType) then return "lime"
        elseif isHerbicide(info.fillType) then return "herbicide"
        elseif isFertilizer(info.fillType) then return "fertilizer"
        else return "sprayer" end
    elseif wat == WorkAreaType.WEEDER then
        return info.isHoeWeeder and "hoe" or "harrow"
    elseif wat == WorkAreaType.MOWER then return "mow"
    elseif wat == WorkAreaType.CUTTER then return "harvest"
    elseif wat == WorkAreaType.WINDROWER then return "windrow"
    elseif wat == WorkAreaType.TEDDER then return "tedder"
    elseif wat == WorkAreaType.BALER then return "baler"
    elseif wat == WorkAreaType.ROLLER then return "roller"
    elseif wat == WorkAreaType.MULCHER then return "mulch"
    elseif wat == WorkAreaType.STONEPICKER then return "stones"
    end
    return "unknown"
end

local CATEGORY_LABEL_IDS = {
    plow="ui_gtf_lbl_plow", cultivator="ui_gtf_lbl_cultivator", sowing="ui_gtf_lbl_sowing",
    lime="ui_gtf_lbl_lime", herbicide="ui_gtf_lbl_herbicide", fertilizer="ui_gtf_lbl_fertilizer",
    sprayer="ui_gtf_lbl_sprayer", hoe="ui_gtf_lbl_hoe", harrow="ui_gtf_lbl_harrow",
    mow="ui_gtf_lbl_mow", harvest="ui_gtf_lbl_harvest", windrow="ui_gtf_lbl_windrow",
    tedder="ui_gtf_lbl_tedder", baler="ui_gtf_lbl_baler", roller="ui_gtf_lbl_roller",
    mulch="ui_gtf_lbl_mulch", stones="ui_gtf_lbl_stones", unknown="ui_gtf_lbl_unknown",
}
-- Uebersetzter Anzeige-Text zum Kategorie-Schluessel -- NUR fuers HUD verwenden
local function getLabelText(catKey)
    return T(CATEGORY_LABEL_IDS[catKey] or "ui_gtf_lbl_unknown")
end

-- ============================================================
-- Anzeige
-- ============================================================
local function dist2D(x1,z1,x2,z2)
    return math.sqrt((x1-x2)^2+(z1-z2)^2)
end

-- Ballen nach Feld gruppieren (nur Ballen, die zum Ladewagen passen).
-- Rueckgabe: balesByField = {[fieldId]={own=N, ext=M}}, sawRound, sawSquare
-- (sawRound/sawSquare werden aus den ECHTEN passenden Ballen ermittelt,
--  nicht aus spec_baleLoader.baleTypes -- dessen Felder sind laufzeitseitig
--  anders benannt als in der XML, siehe Diagnose 15.07.)
--
-- itemSystem-Zugriff: itemSystem.items existiert in der aktuellen Giants-
-- Version nicht mehr (verifiziert per gsGotoBaleDump, 15.07.) -- echte Felder
-- sind itemByUniqueId/itemsToSave/sortedItemsToSave. Wrapper-Struktur der
-- Werte (item.item / item.object / Objekt direkt) ist nicht zu 100% verifiziert,
-- daher defensiv alle drei Faelle abgedeckt.
local function scanBalesPerField(myFarmId, loaderObj)
    local balesByField = {}
    local sawRound, sawSquare = false, false

    local itemSystem = g_currentMission and g_currentMission.itemSystem
    if not itemSystem then return balesByField, sawRound, sawSquare end

    local itemsTable = itemSystem.itemByUniqueId or itemSystem.itemsToSave
        or itemSystem.sortedItemsToSave or itemSystem.items
    if not itemsTable then return balesByField, sawRound, sawSquare end

    for _, item in pairs(itemsTable) do
        local bale = item
        if type(item) == "table" then
            if item.item ~= nil then
                bale = item.item
            elseif item.object ~= nil then
                bale = item.object
            end
        end

        if bale and bale.nodeId then
            -- isBale-Check nach BaleFinder-Vorbild: primaer isa(Bale),
            -- Fallback getFillType fuer gespawnte/Mod-Ballen ohne echte Bale-Klasse
            local isBaleObj = false
            if bale.isa then
                local ok, res = pcall(function() return bale:isa(Bale) end)
                isBaleObj = ok and res == true
            end
            if not isBaleObj then
                isBaleObj = (bale.getFillType ~= nil)
            end

            if isBaleObj then
                local fits = true
                if loaderObj then
                    if loaderObj.getBaleTypeByBale then
                        local ok, bt = pcall(loaderObj.getBaleTypeByBale, loaderObj, bale)
                        fits = ok and bt ~= nil
                    elseif loaderObj.ualIsObjectLoadable then
                        local ok, loadable = pcall(loaderObj.ualIsObjectLoadable, loaderObj, bale)
                        fits = ok and loadable == true
                    end
                end

                if fits then
                    local ok2, x, _, z = pcall(getWorldTranslation, bale.nodeId)
                    if ok2 and g_farmlandManager and g_farmlandManager.getFarmlandAtWorldPosition then
                        local farmland = g_farmlandManager:getFarmlandAtWorldPosition(x, z)
                        if farmland and farmland.field then
                            local fieldId = farmland.field.fieldId
                                or (farmland.field.getId and farmland.field:getId())
                            if fieldId then
                                local ownerFarmId = nil
                                if bale.getOwnerFarmId then
                                    local ok3, ofid = pcall(bale.getOwnerFarmId, bale)
                                    if ok3 then ownerFarmId = ofid end
                                end
                                if ownerFarmId == nil then ownerFarmId = bale.ownerFarmId end

                                -- Echter Feldname (verifiziert gegen Bale.lua-Sourcecode):
                                -- "isRoundbale" mit kleinem b, NICHT "isRoundBale"!
                                if bale.isRoundbale then sawRound = true else sawSquare = true end

                                local entry = balesByField[fieldId]
                                if not entry then
                                    entry = {own = 0, ext = 0}
                                    balesByField[fieldId] = entry
                                end
                                if ownerFarmId == myFarmId then
                                    entry.own = entry.own + 1
                                else
                                    entry.ext = entry.ext + 1
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    return balesByField, sawRound, sawSquare
end

-- v2.7.14: reiner MP-Client? (g_server==nil, verifiziert Architektur-Doku MP-Abschnitt).
-- SP/Host haben immer g_server ~= nil. Grund: Feldzustands-Density-Werte wie
-- limeLevel sind auf dem Client nicht zuverlaessig lesbar (bestaetigt 21.07.:
-- Host korrekt, Client falsch) -> statt Falschzahl ein sprechender Hinweis.
local function isMpClient()
    return g_server == nil
end
-- PF mit pH-Karte aktiv? (dann liefert getPFPhForField echte Werte, siehe dort)
local function isPFActive()
    local pf = FS25_precisionFarming and FS25_precisionFarming._G
        and FS25_precisionFarming._G.g_precisionFarming
    return pf ~= nil and pf.pHMap ~= nil
end

local function buildDisplayLines()
    local vehicle = getControlledVehicle()
    if not vehicle then
        return {
            {"GoToNextField " .. GoToNextField.VERSION, nil, false, 0, "modname"},
            {T("ui_gtf_noVehicle"), nil, false, 0, "header"},
        }
    end

    local info = analyzeVehicle(vehicle)
    if not info.wat and not info.isBaleLoader then
        if info.autoloadState == "disabled" then
            return {
                {"GoToNextField " .. GoToNextField.VERSION, nil, false, 0, "modname"},
                {T("ui_gtf_autoloadDisabled"), nil, false, 0, "header"},
            }
        end
        -- v2.7.12: "notConfigured"-Zweig entfernt (autoloadState wird nie mehr so gesetzt)
        return {
            {"GoToNextField " .. GoToNextField.VERSION, nil, false, 0, "modname"},
            {T("ui_gtf_noImplement"), nil, false, 0, "header"},
        }
    end
    if not g_farmlandManager then
        return {
            {"GoToNextField " .. GoToNextField.VERSION, nil, false, 0, "modname"},
            {T("ui_gtf_noFarmlandManager"), nil, false, 0, "header"},
        }
    end

    if not GoToNextField.myFarmId then
        -- MP-sicher: getFarmId() gibt lokale Farm zurück (verifiziert EasyDevControls L192)
        GoToNextField.myFarmId = g_currentMission:getFarmId()
        -- Fallback für MP falls 0 zurückkommt
        if not GoToNextField.myFarmId or GoToNextField.myFarmId == 0 then
            if g_localPlayer and g_localPlayer.farmId then
                GoToNextField.myFarmId = g_localPlayer.farmId
            end
        end
    end

    local myFarmId = GoToNextField.myFarmId
    local vx, _, vz = getWorldTranslation(vehicle.rootNode)

    -- ── BaleLoader: eigener Scan-Pfad ──────────────────────
    if info.isBaleLoader then
        local sOwn = T("ui_gtf_own")
        local sExt = T("ui_gtf_ext")

        local loaderObj = nil
        for _, obj in ipairs(getAllObjects(vehicle)) do
            if obj.spec_baleLoader and obj.getBaleTypeByBale then
                loaderObj = obj
                break
            elseif obj.spec_universalAutoload and obj.spec_universalAutoload.isAutoloadAvailable
               and not obj.spec_universalAutoload.autoloadDisabled
               and not obj.spec_universalAutoload.isLogTrailer and obj.ualIsObjectLoadable then
                loaderObj = obj
                break
            end
        end

        local balesByField, sawRound, sawSquare = scanBalesPerField(myFarmId, loaderObj)
        local balKat = (sawRound and sawSquare and T("ui_gtf_baleKindBoth"))
                    or (sawRound and T("ui_gtf_baleKindRound"))
                    or (sawSquare and T("ui_gtf_baleKindSquare"))
                    or T("ui_gtf_baleKindBoth")

        local fields = {}
        for fieldId, counts in pairs(balesByField) do
            if counts.own > 0 or counts.ext > 0 then
                for _, farmland in pairs(g_farmlandManager.farmlands) do
                    if farmland.field then
                        local fid = farmland.field.fieldId
                                 or (farmland.field.getId and farmland.field:getId())
                        if fid == fieldId then
                            local fx, fz = farmland.field:getIndicatorPosition()
                            local d = math.floor(math.sqrt((vx-fx)^2 + (vz-fz)^2))
                            local key = "fl_" .. tostring(fieldId)
                            table.insert(fields, {id=fieldId, dist=d, own=counts.own, ext=counts.ext, key=key})
                            break
                        end
                    end
                end
            end
        end
        table.sort(fields, function(a, b)
            if a.own ~= b.own then return a.own > b.own end
            return a.dist < b.dist
        end)

        -- Aktiv/ausgeblendet trennen -- genau wie im Hauptpfad, gleiche
        -- "fl_<id>"-Schluessel, teilt sich die Ausschlussliste mit dem Hauptpfad
        local activeFields, excludedFields = {}, {}
        for _, f in ipairs(fields) do
            if GoToNextField.excluded[f.key] == true then
                table.insert(excludedFields, f)
            else
                table.insert(activeFields, f)
            end
        end

        local header = T("ui_gtf_headerBales", balKat, #activeFields)
        local bLines = {
            {"GoToNextField " .. GoToNextField.VERSION, nil, false, 0, "modname"},
            {header, nil, false, 0, "header"},
        }
        for i = 1, math.min(#activeFields, 8) do
            local f = activeFields[i]
            local infoStr = string.format("%d%s", f.own, sOwn)
            if f.ext > 0 then infoStr = infoStr .. string.format(" %d%s", f.ext, sExt) end
            local txt = string.format("  #%d ~%dm %s", f.id, f.dist, infoStr)
            table.insert(bLines, {txt, f.key, false, 0, "field", "both"})
        end
        if #activeFields > 8 then
            table.insert(bLines, {T("ui_gtf_moreFields", #activeFields-8), nil, false, 0, "info"})
        end
        if #activeFields == 0 then
            table.insert(bLines, {T("ui_gtf_noBalesOwnFields"), nil, false, 0, "info"})
        end
        if GoToNextField.selectMode and #excludedFields > 0 then
            table.insert(bLines, {T("ui_gtf_excludedSeparator"), nil, false, 0, "separator"})
            for i = 1, math.min(#excludedFields, 6) do
                local f = excludedFields[i]
                local txt = string.format("  [X] #%d ~%dm", f.id, f.dist)
                table.insert(bLines, {txt, f.key, true, 0, "excluded"})
            end
        end
        return bLines
    end

    local catKey = getCategoryKey(info)
    local label = getLabelText(catKey)
    -- v2.7.16: fuer Rechtsklick-"erledigt" merken, welche Kategorie gerade zeigt
    -- und welche Frucht jedes Feld traegt (Lookup wird im Scan-Loop befuellt)
    GoToNextField._activeCatKey = catKey
    GoToNextField._fieldFruit = {}

    -- v2.7.17: Pflegereifen-Warnung vorbereiten (global fuers ganze Gespann)
    -- Nur wenn die Fruchtzerstoerung ueberhaupt aktiv ist (Spieleinstellung) UND
    -- das aktuelle Gespann ein zerstoerendes Rad hat. Sonst kann kein Schaden
    -- entstehen -> keine Warnung (self-suppressing).
    local fruitDestrOn = (g_currentMission and g_currentMission.missionInfo
        and g_currentMission.missionInfo.fruitDestruction) == true
    local rigNonCare = fruitDestrOn and rigHasDestroyingWheel(vehicle) or false

    -- v2.7.14: Kalk auf MP-Client ohne PF -> Feldzustand (limeLevel) ist client-
    -- seitig nicht zuverlaessig (nur der Host hat die Wahrheit). Statt einer
    -- falschen, zu kurzen Feldliste einen ehrlichen Hinweis zeigen.
    if catKey == "lime" and isMpClient() and not isPFActive() then
        return {
            {"GoToNextField " .. GoToNextField.VERSION, nil, false, 0, "modname"},
            {T("ui_gtf_limeClientOnly"), nil, false, 0, "header"},
        }
    end

    local vx, _, vz = getWorldTranslation(vehicle.rootNode)
    local matches = {}
    local ownCount = 0

    for flId, farmland in pairs(g_farmlandManager.farmlands) do
        if farmland.farmId == myFarmId and farmland.field then
            ownCount = ownCount + 1
            local fieldNum = farmland.field.fieldId
                          or (farmland.id ~= nil and farmland.id)
                          or flId
            local fieldKey = "fl_" .. tostring(fieldNum)
            local fx, fz = farmland.field:getIndicatorPosition()
            local ok, state = pcall(farmland.field.getFieldState, farmland.field)
            if ok and state then
                state:update(fx, fz)
                local fi  = state.fruitTypeIndex
                local gs  = state.growthState
                local gt  = state.groundType
                GoToNextField._fieldFruit[fieldKey] = fi   -- v2.7.16: fuer Rechtsklick-"erledigt"

                local ok2, matchesGiants, matchesGoTo = pcall(fieldMatches, state, gt, fi, gs, info, fx, fz, farmland.field, fieldKey)
                -- v2.7.16: "erledigt bis naechste Frucht" pruefen (pro Kategorie, an Frucht gekoppelt)
                local doneForCrop = false
                local dMap = GoToNextField.doneByCat[catKey]
                if dMap and dMap[fieldKey] ~= nil then
                    if dMap[fieldKey] == fi then
                        doneForCrop = true          -- noch fuer diese Frucht quittiert
                    else
                        dMap[fieldKey] = nil        -- Frucht gewechselt -> Quittung veraltet -> neu berechnen
                    end
                end
                -- Ausserhalb des Auswahlmodus quittierte Felder komplett verbergen;
                -- im Auswahlmodus zeigen (mit Markierung), damit man sie aufheben kann.
                if ok2 and (matchesGiants == true or matchesGoTo == true)
                   and (not doneForCrop or GoToNextField.selectMode) then
                    local d = dist2D(vx, vz, fx, fz)
                    local gtName = (FieldGroundType.getName and FieldGroundType.getName(gt)) or tostring(gt)
                    local maxGs = 0
                    if fi and fi > 0 then
                        local ft2 = g_fruitTypeManager and g_fruitTypeManager:getFruitTypeByIndex(fi)
                        if ft2 then
                            -- v2.7.18: Nenner = maxHarvestingGrowthState (erntereife Stufe).
                            -- Verifiziert per gtnfFieldDump (25.07.): Soja maxHarv=7 (= Spiel "x/7";
                            -- numFoliageStates=10 war falsch, zu hoch). Luzerne/Gras/Klee maxHarv=4 --
                            -- ersetzt automatisch den frueheren ALFALFA/GRASS/CLOVER-Hardcode (=4).
                            -- Fallback-Kette falls das Feld mal fehlt.
                            maxGs = ft2.maxHarvestingGrowthState
                                or ft2.numGrowthStates
                                or ft2.numFoliageStates
                                or #(ft2.growthStateToName or {})
                        end
                    end
                    -- pH-Wert für Kalk-Anzeige (flächiger Durchschnitt, konsistent mit fieldMatches)
                    local pfPh = nil
                    if isLime(info.fillType) then
                        pfPh = getPFPhForField(farmland.field, fieldKey)
                    end
                    -- Stickstoff-Wert für Dünger-Anzeige
                    local pfNitrogen = nil
                    if isFertilizer(info.fillType) then
                        pfNitrogen = getPFNitrogenForField(farmland.field, fieldKey)
                    end
                    -- Steinbedeckung für Anzeige
                    local pfStones = nil
                    if info.wat == WorkAreaType.STONEPICKER then
                        pfStones = getStonesCoveragePct(farmland.field, fieldKey)
                    end
                    -- v2.7.17: Pflegereifen-Warnung pro Feld. Frucht wird beim
                    -- Befahren zerstoert, wenn growthState im Zerstoerungsfenster
                    -- [minWheelDestructionState, maxWheelDestructionState] der Frucht
                    -- liegt (verifiziert: FSDensityMapUtil.updateWheelDestructionArea).
                    local careWarn = false
                    if GoToNextField.settings.careWarnOn ~= false and rigNonCare and fi and fi > 0 then
                        local dsc = g_fruitTypeManager and g_fruitTypeManager:getFruitTypeByIndex(fi)
                        if dsc and dsc.minWheelDestructionState ~= nil and dsc.maxWheelDestructionState ~= nil
                           and gs ~= nil and gs >= dsc.minWheelDestructionState and gs <= dsc.maxWheelDestructionState then
                            careWarn = true
                        end
                    end
                    table.insert(matches, {
                        name     = tostring(fieldNum),
                        key      = fieldKey,
                        dist     = math.floor(d),
                        gs       = gs or 0,
                        maxGs    = maxGs,
                        gt       = gtName,
                        ws       = state.weedState or 0,
                        sl       = state.sprayLevel or 0,
                        pfPh     = pfPh,
                        pfN      = pfNitrogen,
                        pfStones = pfStones,
                        excluded = GoToNextField.excluded[fieldKey] == true,
                        doneForCrop = doneForCrop,   -- v2.7.16
                        careWarn = careWarn,         -- v2.7.17 Pflegereifen
                        matchesGiants = matchesGiants,
                        matchesGoTo   = matchesGoTo,
                    })
                end
            end
        end
    end

    -- Farmland-Referenzen für Marker speichern
    GoToNextField._lastFarmlands = {}
    for flId, farmland in pairs(g_farmlandManager.farmlands) do
        if farmland.farmId == myFarmId and farmland.field then
            -- Gleicher Key wie im Scan-Loop oben
            local fieldNum = farmland.field.fieldId
                          or (farmland.id ~= nil and farmland.id)
                          or flId
            local fieldKey = "fl_" .. tostring(fieldNum)
            GoToNextField._lastFarmlands[fieldKey] = farmland
        end
    end

    -- Im Selectmodus: alle ausgeblendeten Felder anzeigen, auch wenn sie nicht matchen
    -- Damit kann man sie per Klick wieder einblenden
    if GoToNextField.selectMode then
        local matchedKeys = {}
        for _, m in ipairs(matches) do
            matchedKeys[m.key] = true
        end
        for flId, farmland in pairs(g_farmlandManager.farmlands) do
            if farmland.farmId == myFarmId and farmland.field then
                local fieldNum = (farmland.field and farmland.field.fieldId)
                              or (farmland.id ~= nil and farmland.id)
                              or flId
                local fieldKey = "fl_" .. tostring(fieldNum)
                if GoToNextField.excluded[fieldKey] == true and not matchedKeys[fieldKey] then
                    local fx2, fz2 = farmland.field:getIndicatorPosition()
                    if fx2 == nil then fx2 = 0 end
                    if fz2 == nil then fz2 = 0 end
                    local d = dist2D(vx, vz, fx2, fz2)
                    table.insert(matches, {
                        name          = tostring(farmland.field.fieldId or farmland.name or fieldNum or "?"),
                        key           = fieldKey,
                        dist          = math.floor(d),
                        gs            = 0,
                        gt            = "?",
                        ws            = 0,
                        sl            = 0,
                        excluded      = true,
                        matchesGiants = false,
                        matchesGoTo   = false,
                    })
                end
            end
        end
    end

    -- Aktive und ausgeblendete trennen
    local active, excluded = {}, {}
    for _, m in ipairs(matches) do
        if m.excluded then
            table.insert(excluded, m)
        else
            table.insert(active, m)
        end
    end

    -- Aktive: growthState DESC, dann Distanz
    if catKey == "lime" then
        -- Kalk: erst nach pH aufsteigend (schlechtester zuerst), dann Distanz
        table.sort(active, function(a, b)
            local phA = a.pfPh or 99
            local phB = b.pfPh or 99
            if math.abs(phA - phB) > 0.001 then return phA < phB end
            return a.dist < b.dist
        end)
    elseif catKey == "fertilizer" then
        -- Dünger: erst nach N-Menge aufsteigend (wenigste zuerst), dann Distanz
        table.sort(active, function(a, b)
            local nA = a.pfN or 999
            local nB = b.pfN or 999
            if math.abs(nA - nB) > 0.5 then return nA < nB end
            return a.dist < b.dist
        end)
    elseif catKey == "stones" then
        -- Steine: Kategorie-Stufe zuerst (VIEL!=3 > viel=2 > mittel=1 > wenig=0), dann %, dann Distanz
        local function stoneStufe(pct)
            if pct >= 5.0 then return 3
            elseif pct >= 2.0 then return 2
            elseif pct >= 0.5 then return 1
            else return 0 end
        end
        table.sort(active, function(a, b)
            local sA = a.pfStones or 0
            local sB = b.pfStones or 0
            local stA = stoneStufe(sA)
            local stB = stoneStufe(sB)
            if stA ~= stB then return stA > stB end
            if math.abs(sA - sB) > 0.1 then return sA > sB end
            return a.dist < b.dist
        end)
    else
        table.sort(active,   function(a,b) if a.gs~=b.gs then return a.gs>b.gs end return a.dist<b.dist end)
    end
    -- Ausgeblendete: nach Distanz
    table.sort(excluded, function(a,b) return a.dist < b.dist end)

    if #active == 0 and not GoToNextField.selectMode then
        local msg = #excluded > 0
            and T("ui_gtf_noFieldExcluded", label, #excluded)
            or  T("ui_gtf_noFieldOwn", label, ownCount)
        return {
            {"GoToNextField " .. GoToNextField.VERSION, nil, false, 0, "modname"},
            {msg, nil, false, 0, "header"},
        }
    end

    local lines = {}
    -- Modname-Zeile
    table.insert(lines, {"GoToNextField " .. GoToNextField.VERSION, nil, false, 0, "modname"})
    -- Header: Anzahl aktiver Felder, Hinweis auf ausgeblendete
    local exHint = #excluded > 0 and T("ui_gtf_hintExcluded", #excluded) or ""
    local header = T("ui_gtf_header", label, #active, exHint)
    table.insert(lines, {header, nil, false, 0, "header"})

    -- Legende nur zeigen, wenn unter den aktiven Feldern wirklich ein
    -- Giants/GoTo-Unterschied vorkommt -- sonst waere sie nur Datenmuell
    -- (bei vielen WorkAreaTypes liefern Giants und GoTo aktuell identische
    -- Werte, siehe fieldMatches; Legende dann sinnlos)
    local anyDiffers = false
    for _, m in ipairs(active) do
        if (m.matchesGiants and not m.matchesGoTo) or (m.matchesGoTo and not m.matchesGiants) then
            anyDiffers = true
            break
        end
    end
    if anyDiffers then
        table.insert(lines, {"legend", nil, false, 0, "legend"})
    end

    -- v2.7.17: Pflegereifen-Legende nur zeigen, wenn wirklich ein Feld betroffen ist
    local anyCare = false
    for _, m in ipairs(active) do
        if m.careWarn then anyCare = true break end
    end
    if anyCare then
        table.insert(lines, {T("ui_gtf_careLegend"), nil, false, 0, "carelegend"})
    end

    -- Aktive Felder (max 8)
    for i = 1, math.min(#active, 8) do
        local m = active[i]
        local infoStr = nil
        local pfColor = nil

        -- PF-Farbschema exakt wie PF-Karte
        local function pfColorN(n)
            if n < 20  then return {1.0, 0.10, 0.05} end
            if n < 40  then return {1.0, 0.40, 0.05} end
            if n < 60  then return {1.0, 0.60, 0.05} end
            return            {1.0, 0.80, 0.10}
        end
        local function pfColorPh(ph)
            if ph < 4.75 then return {1.0, 0.10, 0.05} end
            if ph < 5.25 then return {1.0, 0.45, 0.05} end
            if ph < 5.75 then return {1.0, 0.75, 0.10} end
            return             {0.75, 1.0,  0.20}
        end
        local function pfColorStones(pct)
            if pct >= 2.0 then return {1.0, 0.10, 0.05} end
            if pct >= 0.5 then return {1.0, 0.55, 0.05} end
            return                    {1.0, 0.80, 0.10}
        end

        if catKey == "lime" then
            if m.pfPh ~= nil then
                infoStr = string.format("pH:%.2f", m.pfPh)
                pfColor = pfColorPh(m.pfPh)
            else
                infoStr = T("ui_gtf_noLimeData")
            end
        elseif catKey == "fertilizer" then
            if m.pfN ~= nil then
                infoStr = string.format("N:%dkg", math.floor(m.pfN))
                pfColor = pfColorN(m.pfN)
            else
                infoStr = T("ui_gtf_noSprayData")
            end
        elseif catKey == "stones" then
            if m.pfStones ~= nil then
                local kat = m.pfStones >= 5.0 and T("ui_gtf_stoneKatViel") or (m.pfStones >= 2.0 and T("ui_gtf_stoneKatViel2") or (m.pfStones >= 0.5 and T("ui_gtf_stoneKatMittel") or T("ui_gtf_stoneKatWenig")))
                infoStr = string.format("%.1f%%(%s)", m.pfStones, kat)
                pfColor = pfColorStones(m.pfStones)
            else
                infoStr = ""
            end
        elseif catKey == "baler" or catKey == "windrow" or catKey == "tedder" then
            -- v2.8.3: Walzen wieder MIT Wachstumszahl -- mit dem Giants/GoTo-Farbschema
            -- ist die Stufe informativ (blau + "6/8" = zu weit gewachsen, deshalb nur
            -- Giants). Rueckgaengig gegenueber v2.8.2.
            -- Feld ist bereits gemaeht/geschwadet -- Wachstumsstufe der Restfrucht
            -- ist hier irrelevant und kann durch den "gemaeht"-Zustand verzerrte
            -- Werte liefern (siehe 19.07., "5/4" bei Presse). Lieber weglassen
            -- als Datenmuell zeigen.
            infoStr = ""
        elseif m.maxGs and m.maxGs > 0 then
            -- v2.7.18: gs kann bei geschnittenen/vertrockneten Feldern > maxHarv
            -- sein (z.B. Luzerne gs=5=cutState bei maxHarv=4). Dann kein "5/4"
            -- zeigen -- nur die reine Stufe, statt verwirrender Bruch.
            if m.gs and m.gs > m.maxGs then
                infoStr = tostring(m.gs)
            else
                infoStr = string.format("%d/%d", m.gs, m.maxGs)
            end
        elseif m.maxGs == 0 and m.gs == 0 then
            infoStr = ""
        else
            infoStr = tostring(m.gs or 0)
        end

        local src = "both"
        if m.matchesGiants and not m.matchesGoTo then src = "giants"
        elseif m.matchesGoTo and not m.matchesGiants then src = "goto"
        end

        -- W nur bei Herbizid-Sprayer und Weeder
        local showWeed = (wat == WorkAreaType.SPRAYER and isHerbicide(info.fillType))
                      or wat == WorkAreaType.WEEDER
        local wStr = showWeed and string.format(" W:%d", m.ws) or ""

        local doneMark = m.doneForCrop and (" " .. T("ui_gtf_doneMark")) or ""   -- v2.7.16
        -- v2.7.18: careWarn wird als separates ROTES Segment gerendert (siehe onDraw),
        -- NICHT mehr in den Text eingebaut -- Flag als Tuple-Element 9.
        local careWarn = m.careWarn == true
        if pfColor ~= nil and infoStr ~= nil and infoStr ~= "" then
            -- Zweifarbig: Feldnummer in Feldfarbe, PF-Info in PF-Farbe
            local baseTxt = string.format("  #%s ~%dm ", m.name, m.dist)
            local pfTxt   = string.format("%s%s%s", infoStr, wStr, doneMark)
            table.insert(lines, {baseTxt, m.key, false, m.gs, "field", src, pfTxt, pfColor, careWarn})
        else
            local txt = (infoStr ~= nil and infoStr ~= "")
                and string.format("  #%s ~%dm %s%s%s", m.name, m.dist, infoStr, wStr, doneMark)
                or  string.format("  #%s ~%dm%s%s", m.name, m.dist, wStr, doneMark)
            table.insert(lines, {txt, m.key, false, m.gs, "field", src, nil, nil, careWarn})
        end
    end
    if #active > 8 then
        table.insert(lines, {T("ui_gtf_moreFields", #active-8), nil, false, 0, "info"})
    end

    -- Ausgeblendete: nur im Auswahlmodus anzeigen
    if GoToNextField.selectMode and #excluded > 0 then
        table.insert(lines, {T("ui_gtf_excludedSeparator"), nil, false, 0, "separator"})
        for i = 1, math.min(#excluded, 6) do
            local m = excluded[i]
            local txt = string.format("  [X] #%s ~%dm", m.name, m.dist)
            table.insert(lines, {txt, m.key, true, m.gs, "excluded"})
        end
    end

    -- Karten-Marker aktualisieren (nur aktive Felder)
    updateMapHotspots(matches)

    return lines
end

-- ============================================================
-- HUD
-- ============================================================
local function onDraw()
    if not GoToNextField.isVisible or #GoToNextField.displayLines == 0 then return end

    local x     = 0.50
    local s     = 0.017
    local sHint = 0.014
    local lineH = 0.022
    local padX  = 0.18   -- halbe Breite des Hintergrunds
    local padY  = 0.006

    local numLines = #GoToNextField.displayLines
    -- +2: Hinweis-Zeile unten + Abstand
    local totalH = (numLines + 1) * lineH + padY * 2
    local yTop   = 0.88

    GoToNextField.lineRects = {}

    -- ── Hintergrund-Balken (halbtransparent dunkel) ──────────
    local bgX = x - padX
    local bgY = yTop - totalH + padY
    local bgW = padX * 2
    local bgH = totalH
    -- Weißes Overlay mit Alpha (LS25 hat keinen eigenen fillRect, wir nutzen renderOverlay mit Overlay-Objekt)
    -- Fallback: dunkle Schatten-Texte reichen oft – aber wir können GuiOverlay nutzen
    -- Wir zeichnen einen Rect via setOverlayColor + renderOverlay wenn verfügbar
    if GuiUtils ~= nil and GuiUtils.WHITE_PIXEL ~= nil then
        setOverlayColor(GuiUtils.WHITE_PIXEL, 0.05, 0.05, 0.08, 0.72)
        renderOverlay(GuiUtils.WHITE_PIXEL, bgX, bgY, bgW, bgH)
    end

    setTextBold(true)
    setTextAlignment(RenderText.ALIGN_CENTER)

    -- Farben für Giants/GoTo-Markierung (siehe GoToNextField.COLOR_*)
    local COLOR_GIANTS = GoToNextField.COLOR_GIANTS
    local COLOR_GOTO   = GoToNextField.COLOR_GOTO
    local COLOR_BOTH   = GoToNextField.COLOR_BOTH

    -- ── Feldzeilen ────────────────────────────────────────────
    for i, entry in ipairs(GoToNextField.displayLines) do
        local line  = entry[1]
        local key   = entry[2]
        local excl  = entry[3]
        local kind  = entry[5] or "field"
        local src   = entry[6]
        local y = yTop - (i-1) * lineH

        local isHovered = GoToNextField.selectMode
            and GoToNextField.hoveredLine == i
            and key ~= nil

        -- Hover-Highlight
        if isHovered then
            if GuiUtils ~= nil and GuiUtils.WHITE_PIXEL ~= nil then
                setOverlayColor(GuiUtils.WHITE_PIXEL, 0.3, 0.3, 0.0, 0.4)
                renderOverlay(GuiUtils.WHITE_PIXEL, x - padX + 0.005, y - 0.002, padX*2 - 0.01, lineH - 0.002)
            end
        end

        -- Klickbereich registrieren
        if key ~= nil then
            GoToNextField.lineRects[i] = {
                x1=x-padX, y1=y-0.003, x2=x+padX, y2=y+s+0.003,
                key=key, excl=excl
            }
        end

        -- Textfarbe je nach Zeilentyp
        if kind == "modname" then
            setTextColor(0.55, 0.75, 1.0, 0.80)
        elseif kind == "header" then
            setTextColor(1.0, 0.88, 0.0, 1.0)
        elseif kind == "legend" then
            local sBeide = T("ui_gtf_legendBoth")
            local sp  = getTextWidth(sHint, " ")
            local wG  = getTextWidth(sHint, "Giants")
            local wT  = getTextWidth(sHint, "GoTo")
            local wB  = getTextWidth(sHint, sBeide)
            local tot = wG + sp + wT + sp + wB
            local lx  = bgX + (bgW - tot) * 0.5
            setTextAlignment(RenderText.ALIGN_LEFT)
            setTextColor(COLOR_GIANTS[1], COLOR_GIANTS[2], COLOR_GIANTS[3], 1.0)
            renderText(lx, y, sHint, "Giants")
            setTextColor(COLOR_GOTO[1], COLOR_GOTO[2], COLOR_GOTO[3], 1.0)
            renderText(lx + wG + sp, y, sHint, "GoTo")
            setTextColor(COLOR_BOTH[1], COLOR_BOTH[2], COLOR_BOTH[3], 1.0)
            renderText(lx + wG + sp + wT + sp, y, sHint, sBeide)
            setTextAlignment(RenderText.ALIGN_CENTER)
        elseif kind == "separator" then
            setTextColor(0.6, 0.6, 0.6, 0.9)
        elseif kind == "excluded" then
            if isHovered then setTextColor(1.0, 0.8, 0.2, 1.0)
            else setTextColor(0.55, 0.55, 0.55, 0.9) end
        elseif kind == "info" then
            setTextColor(0.7, 0.7, 0.7, 0.9)
        elseif kind == "carelegend" then
            setTextColor(1.0, 0.13, 0.08, 1.0)   -- v2.7.18: leuchtend rot (Pflegereifen)
        elseif isHovered then
            setTextColor(1.0, 1.0, 0.2, 1.0)
        elseif kind == "field" and src ~= nil then
            local c = (src == "giants") and COLOR_GIANTS
                   or (src == "goto"   and COLOR_GOTO or COLOR_BOTH)
            setTextColor(c[1], c[2], c[3], 1.0)
        else
            setTextColor(0.95, 0.95, 0.95, 1.0)
        end

        -- Feldzeile: baseTxt (Feldfarbe) + optional pfTxt (PF-Farbe) + optional
        -- rotes careMark [!] (v2.7.18). Alle drei Segmente linksbündig
        -- aneinandergesetzt und gemeinsam zentriert.
        local pfTxt    = entry[7]
        local pfColor  = entry[8]
        local careWarn = entry[9] == true
        if kind == "field" and not isHovered and (pfTxt ~= nil or careWarn) then
            local baseStr = tostring(line or "")
            local careStr = careWarn and (" " .. T("ui_gtf_careWarn")) or ""
            local wBase   = getTextWidth(s, baseStr)
            local wPf     = (pfTxt ~= nil) and getTextWidth(s, pfTxt) or 0
            local wCare   = careWarn and getTextWidth(s, careStr) or 0
            local startX  = x - (wBase + wPf + wCare) * 0.5
            setTextAlignment(RenderText.ALIGN_LEFT)
            -- Basis in bereits gesetzter Feldfarbe
            renderText(startX, y, s, baseStr)
            local cx = startX + wBase
            if pfTxt ~= nil then
                local pc = pfColor or {0.95, 0.95, 0.95}
                setTextColor(pc[1], pc[2], pc[3], 1.0)
                renderText(cx, y, s, pfTxt)
                cx = cx + wPf
            end
            if careWarn then
                setTextColor(1.0, 0.13, 0.08, 1.0)   -- leuchtend rot
                renderText(cx, y, s, careStr)
            end
            setTextAlignment(RenderText.ALIGN_CENTER)
        elseif kind ~= "legend" then
            renderText(x, y, (kind == "modname") and sHint or s, tostring(line or ""))
        end
    end

    -- ── Hinweis-Zeile ────────────────────────────────────────
    local hintY = yTop - numLines * lineH
    if GoToNextField.selectMode then
        setTextColor(0.2, 1.0, 0.8, 1.0)
        renderText(x, hintY, sHint, T("ui_gtf_hintSelectMode"))
    else
        setTextColor(0.45, 0.75, 1.0, 0.85)
        renderText(x, hintY, sHint, T("ui_gtf_hintToggleFields"))
    end

    setTextBold(false)
    setTextAlignment(RenderText.ALIGN_LEFT)
    setTextColor(1, 1, 1, 1)
end

-- ============================================================
-- Mouse
-- ============================================================
function GoToNextField:mouseEvent(posX, posY, isDown, isUp, button)
    if not GoToNextField.isVisible or not GoToNextField.selectMode then return end

    GoToNextField.hoveredLine = nil
    for i, rect in pairs(GoToNextField.lineRects) do
        if posX >= rect.x1 and posX <= rect.x2 and posY >= rect.y1 and posY <= rect.y2 then
            GoToNextField.hoveredLine = i
            break
        end
    end

    if isDown and GoToNextField.hoveredLine then
        local rect = GoToNextField.lineRects[GoToNextField.hoveredLine]
        if rect and rect.key then
            if button == Input.MOUSE_BUTTON_LEFT then
                GoToNextField.askFieldAction(rect.key, "exclude")   -- dauerhaft aus-/einblenden
            elseif button == Input.MOUSE_BUTTON_RIGHT then
                GoToNextField.askFieldAction(rect.key, "done")      -- erledigt bis naechste Frucht
            end
        end
    end
end

-- v2.7.16: Sicherheitsabfrage vor BEIDEN Klick-Aktionen (nativer Giants-YesNoDialog).
-- Signatur verifiziert aus Courseplay: YesNoDialog.show(cb, target, text, 6x nil, arg);
-- cb(target, clickOk, arg), clickOk=true bei "Ja".
function GoToNextField.askFieldAction(key, mode)
    local fieldNum = tostring(key):gsub("^fl_", "")
    local textKey
    if mode == "exclude" then
        textKey = GoToNextField.excluded[key] and "ui_gtf_confirmShow" or "ui_gtf_confirmExclude"
    else
        local cat  = GoToNextField._activeCatKey
        local dMap = cat and GoToNextField.doneByCat[cat]
        local isDone = dMap and dMap[key] ~= nil
        textKey = isDone and "ui_gtf_confirmUndone" or "ui_gtf_confirmDone"
    end
    local arg = { key = key, mode = mode }
    if YesNoDialog ~= nil and YesNoDialog.show ~= nil then
        YesNoDialog.show(GoToNextField.onConfirmFieldAction, GoToNextField,
            T(textKey, fieldNum), nil, nil, nil, nil, nil, nil, arg)
    else
        GoToNextField.onConfirmFieldAction(GoToNextField, true, arg)  -- Fallback ohne Dialog
    end
end

function GoToNextField.onConfirmFieldAction(target, clickOk, arg)
    if not clickOk or not arg or not arg.key then return end
    local key = arg.key
    if arg.mode == "exclude" then
        if GoToNextField.excluded[key] then GoToNextField.excluded[key] = nil
        else GoToNextField.excluded[key] = true end
    elseif arg.mode == "done" then
        local cat = GoToNextField._activeCatKey
        if cat then
            GoToNextField.doneByCat[cat] = GoToNextField.doneByCat[cat] or {}
            local dMap = GoToNextField.doneByCat[cat]
            if dMap[key] ~= nil then
                dMap[key] = nil                                  -- Quittung aufheben
            else
                dMap[key] = GoToNextField._fieldFruit[key] or 0  -- aktuelle Frucht quittieren
            end
        end
    end
    GoToNextField.displayLines = buildDisplayLines()
end

local function setSelectMode(active)
    GoToNextField.selectMode = active
    -- MP-sicher: Mauszeiger nur für lokalen Spieler setzen
    if g_inputBinding then
        local isLocalPlayerActive = g_localPlayer ~= nil
            and (g_localPlayer.controlledVehicle ~= nil
              or (g_currentMission and g_currentMission.controlledVehicle ~= nil))
        if not active or isLocalPlayerActive then
            g_inputBinding:setShowMouseCursor(active)
        end
    end
    if not active then GoToNextField.hoveredLine = nil end
end

-- ============================================================
-- Update
-- ============================================================
local function onUpdate(dt)
    -- Sicherheitsnetz: Fahrzeug komplett verlassen waehrend Auswahlmodus aktiv
    -- -> sauber verlassen statt Kamera fuer immer gesperrt zu lassen (Bug 17.07.)
    if GoToNextField.selectMode and getControlledVehicle() == nil then
        setSelectMode(false)
    end

    local shiftDown = Input.isKeyPressed(Input.KEY_lshift) or Input.isKeyPressed(Input.KEY_rshift)
    local nDown = Input.isKeyPressed(Input.KEY_n)
    local comboDown = shiftDown and nDown

    if comboDown then
        if not GoToNextField.keyWasDown then
            GoToNextField.keyWasDown = true
            GoToNextField.keyHoldTimer = 0
            GoToNextField.longPressHandled = false
        else
            GoToNextField.keyHoldTimer = GoToNextField.keyHoldTimer + dt
            if GoToNextField.keyHoldTimer >= GoToNextField.KEY_LONG_PRESS
            and not GoToNextField.longPressHandled then
                GoToNextField.longPressHandled = true
                if GoToNextField.isVisible then
                    setSelectMode(not GoToNextField.selectMode)
                end
            end
        end
    else
        if GoToNextField.keyWasDown then
            if not GoToNextField.longPressHandled then
                GoToNextField.myFarmId = nil
                GoToNextField.isVisible = not GoToNextField.isVisible
                if GoToNextField.isVisible then
                    -- Caches leeren damit frisch bearbeitete Felder neu gelesen werden
                    _pfPhFieldCache  = {}
                    _pfNFieldCache   = {}
                    _stoneFieldCache = {}
                    GoToNextField.updateTimer = GoToNextField.UPDATE_INTERVAL
                    GoToNextField.displayLines = buildDisplayLines()
                else
                    if GoToNextField.selectMode then setSelectMode(false) end
                    GoToNextField.displayLines = {}
                    clearMapHotspots()
                end
            end
            -- v2.7.13: Reset der Tasten-Flags IMMER beim Loslassen. Vorher stand er
            -- faelschlich im "if not longPressHandled"-Zweig -> nach einem Langdruck
            -- (Auswahlmodus rein/raus) wurde er uebersprungen, keyWasDown blieb auf
            -- true haengen und das HUD liess sich nicht mehr schliessen.
            GoToNextField.keyWasDown = false
            GoToNextField.keyHoldTimer = 0
            GoToNextField.longPressHandled = false
        end
    end

    if not GoToNextField.isVisible then return end
    GoToNextField.updateTimer = GoToNextField.updateTimer + dt
    if GoToNextField.updateTimer < GoToNextField.UPDATE_INTERVAL then return end
    GoToNextField.updateTimer = 0
    GoToNextField.displayLines = buildDisplayLines()
end

-- ============================================================
-- Hooks
-- ============================================================
if BaseMission.mouseEvent ~= nil then
    BaseMission.mouseEvent = Utils.appendedFunction(BaseMission.mouseEvent, function(self, posX, posY, isDown, isUp, button)
        if self == g_currentMission then GoToNextField:mouseEvent(posX, posY, isDown, isUp, button) end
    end)
else
    BaseMission.mouseEvent = function(self, posX, posY, isDown, isUp, button)
        if self == g_currentMission then GoToNextField:mouseEvent(posX, posY, isDown, isUp, button) end
    end
end

BaseMission.draw = Utils.appendedFunction(BaseMission.draw, function(self)
    if self == g_currentMission then onDraw() end
end)

BaseMission.update = Utils.appendedFunction(BaseMission.update, function(self, dt)
    if self == g_currentMission then onUpdate(dt) end
end)

-- ============================================================
-- v2.7.20: Taste "Feld-Labels an/aus" unten im Karten-Menue.
-- KORREKTUR gegenueber v2.7.15: Der Karten-Frame (InGameMenuMapFrame) nutzt
-- NICHT die Standard-menuButtonInfo-API (das ist das Muster fuer ANDERE Frames,
-- z.B. Courseplay). Verifiziert am decompilierten InGameMenuMapFrame.lua:
-- der Frame meldet seine unteren Tasten ueber
--   g_inputBinding:registerActionEvent(InputAction.MENU_MAP_ACTION_1, self, cb,
--        false, true, false, true)
-- innerhalb seines eigenen Input-Kontexts "MENU_MAP_OVERVIEW" an (das ist z.B.
-- das "ALLE ABWAEHLEN Y"). Beim angehaengten onFrameOpen ist dieser Kontext
-- bereits aktiv -> unser registerActionEvent landet automatisch dort und feuert
-- nur im Karten-Menue. Abmelden im onFrameClose.
-- Kein Speichern -> Default AN pro Spielstart, innerhalb der Sitzung konsistent.
-- ============================================================
local function gtfMapLabelText()
    return GoToNextField.settings.mapLabels and T("ui_gtf_mapLabelsHide") or T("ui_gtf_mapLabelsShow")
end

-- Callback (Signatur wie FS25-ActionEvents: target:cb(actionName, inputValue, ...))
function GoToNextField.onMapLabelToggle(self)
    GoToNextField.settings.mapLabels = not GoToNextField.settings.mapLabels
    GoToNextField.saveSettings()
    updateMapHotspots(GoToNextField._lastMatches or {})
    GoToNextField.applySettingsToControls()
    if g_inputBinding and GoToNextField._mapLabelEventId then
        g_inputBinding:setActionEventText(GoToNextField._mapLabelEventId, gtfMapLabelText())
    end
end

if InGameMenuMapFrame ~= nil and InGameMenuMapFrame.onFrameOpen ~= nil then
    InGameMenuMapFrame.onFrameOpen = Utils.appendedFunction(InGameMenuMapFrame.onFrameOpen, function(self)
        if g_inputBinding == nil or InputAction == nil or InputAction.MENU_EXTRA_1 == nil then
            dbg("[GoToNextField] MapLabel-Hook: g_inputBinding/InputAction fehlt -> uebersprungen")
            return
        end
        -- alten Event (falls von vorherigem Open) sicher entfernen
        g_inputBinding:removeActionEventsByActionName(InputAction.MENU_EXTRA_1)
        local ok, eventId = g_inputBinding:registerActionEvent(
            InputAction.MENU_EXTRA_1, GoToNextField, GoToNextField.onMapLabelToggle,
            false, true, false, true)
        GoToNextField._mapLabelEventId = eventId
        if eventId ~= nil then
            g_inputBinding:setActionEventText(eventId, gtfMapLabelText())
            if g_inputBinding.setActionEventTextVisibility then
                g_inputBinding:setActionEventTextVisibility(eventId, true)
            end
            if g_inputBinding.setActionEventActive then
                g_inputBinding:setActionEventActive(eventId, true)
            end
        end
        -- v2.7.20 Diagnose: bestaetigt, dass der Hook feuert + welche Taste zugewiesen ist
        local keyTxt = "?"
        if g_inputBinding.getActionEventFirstKeyText then
            local okk, kt = pcall(g_inputBinding.getActionEventFirstKeyText, g_inputBinding, eventId)
            if okk then keyTxt = tostring(kt) end
        end
        dbg(string.format("[GoToNextField] MapLabel-Hook aktiv: ok=%s eventId=%s taste=%s labels=%s",
            tostring(ok), tostring(eventId), keyTxt, tostring(GoToNextField.settings.mapLabels)))
    end)
end

if InGameMenuMapFrame ~= nil and InGameMenuMapFrame.onFrameClose ~= nil then
    InGameMenuMapFrame.onFrameClose = Utils.prependedFunction(InGameMenuMapFrame.onFrameClose, function(self)
        if g_inputBinding ~= nil and InputAction ~= nil and InputAction.MENU_EXTRA_1 ~= nil then
            g_inputBinding:removeActionEventsByActionName(InputAction.MENU_EXTRA_1)
        end
        GoToNextField._mapLabelEventId = nil
    end)
end

-- ============================================================
-- v2.8.0: Einstellungen im Giants-Einstellungsmenue (eigener "GoTo"-Abschnitt
-- in "Allgemeine Einstellungen"). Vorbild: FS25_RealisticAnimalLosses (klont in
-- pageSettings.generalSettingsLayout). RISIKOARM: geklonte Regler bekommen einen
-- EIGENEN Callback (kein Kapern der nativen Einstellung) + zusaetzlich Auslesen
-- beim Schliessen. Alles in pcall -> ein GUI-Fehler bricht nie den Mod.
-- ============================================================
local function gtfNearestIndex(vals, v)
    local best, bd = 1, math.huge
    for i, val in ipairs(vals) do
        local d = math.abs((tonumber(val) or 0) - (tonumber(v) or 0))
        if d < bd then bd, best = d, i end
    end
    return best
end

local function gtfSettingDefs()
    local s = GoToNextField.SETTINGS_STEPS
    local function mk(vals, fmt) local t={} for _,v in ipairs(vals) do t[#t+1]=string.format(fmt, v) end return t end
    return {
        { key="nThreshold", labelKey="ui_gtf_setN",     tt="ui_gtf_ttN",     vals=s.nThreshold, texts=mk(s.nThreshold, "%d") },
        { key="limePh",     labelKey="ui_gtf_setLime",  tt="ui_gtf_ttLime",  vals=s.limePh,     texts=mk(s.limePh, "%.2f") },
        { key="stonePct",   labelKey="ui_gtf_setStone", tt="ui_gtf_ttStone", vals=s.stonePct,   texts=mk(s.stonePct, "%.2f%%") },
        { key="careWarnOn", labelKey="ui_gtf_setCare",  tt="ui_gtf_ttCare",  isBool=true,       texts={T("ui_gtf_off"), T("ui_gtf_on")} },
        { key="mapLabels",  labelKey="ui_gtf_setLabels",tt="ui_gtf_ttLabels",isBool=true,       texts={T("ui_gtf_off"), T("ui_gtf_on")} },
    }
end

-- v2.8.1: Tooltip des geklonten Reglers setzen. Deckt beide moeglichen
-- FS25-Mechanismen ab: (a) element.toolTip als STRING (aus XML toolTip-Attribut,
-- vom Klon geerbt = Waehrungs-Text) und (b) ein Tooltip-Text-Kind (Profil
-- "...Tooltip"). Referenzen (Tabellen) werden NICHT ueberschrieben.
local function gtfSetToolTip(box, opt, str)
    if str == nil or str == "" then return end
    local function trySet(el)
        if el == nil then return end
        if el.toolTip == nil or type(el.toolTip) == "string" then el.toolTip = str end
    end
    trySet(opt)
    trySet(box)
    local function rec(el)
        if el == nil then return end
        local prof = tostring(el.profile or ""):lower()
        if prof:find("tooltip") and type(el.setText) == "function" then
            el:setText(str)
        end
        for _, c in ipairs(el.elements or {}) do rec(c) end
    end
    rec(box)
end

-- Direkt-Kinder eines Containers nach Regler + Titel-Text abklopfen (duck typing)
local function gtfFindOptAndTitle(box)
    local opt, title
    for _, c in ipairs(box.elements or {}) do
        if type(c.setTexts) == "function" and type(c.setState) == "function" then
            opt = opt or c
        elseif type(c.setText) == "function" then
            title = title or c
        end
    end
    return opt, title
end

local function gtfCurIndex(def)
    local s = GoToNextField.settings
    if def.isBool then return (s[def.key] ~= false) and 2 or 1 end
    return gtfNearestIndex(def.vals, s[def.key])
end

-- Regler-Zustand -> settings schreiben + speichern (signatur-agnostisch)
local function gtfApplyRow(def, opt)
    local ok, st = pcall(opt.getState, opt)
    if not ok or st == nil then return end
    local s = GoToNextField.settings
    if def.isBool then
        s[def.key] = (st == 2)
    else
        local v = def.vals[st]
        if v ~= nil then s[def.key] = v end
    end
    GoToNextField.saveSettings()
end

function GoToNextField.injectSettings(frame)
    local layout = frame.generalSettingsLayout
    if layout == nil then error("generalSettingsLayout fehlt") end
    local multiTmpl = frame.multiMoneyUnit and frame.multiMoneyUnit.parent
    if multiTmpl == nil then error("MultiTextOption-Template (multiMoneyUnit) fehlt") end

    GoToNextField._settingRows = {}

    -- Abschnitts-Ueberschrift: bestehende sectionHeader-Zeile klonen wenn moeglich
    local headerTmpl
    for _, el in ipairs(layout.elements) do
        if el.name == "sectionHeader" then headerTmpl = el break end
    end
    if headerTmpl ~= nil then
        local h = headerTmpl:clone(layout)
        h.name = "sectionHeader"
        local _, ht = gtfFindOptAndTitle(h)
        if ht == nil and type(h.setText) == "function" then ht = h end
        if ht ~= nil then ht:setText(T("ui_gtf_settingsHeader")) end
    end

    for _, def in ipairs(gtfSettingDefs()) do
        local box = multiTmpl:clone(layout)
        box.name = nil
        local opt, title = gtfFindOptAndTitle(box)
        if title ~= nil then title:setText(T(def.labelKey)) end
        gtfSetToolTip(box, opt, T(def.tt))   -- v2.8.1: geerbten Waehrungs-Tooltip ersetzen
        if opt ~= nil then
            opt:setTexts(def.texts)
            opt:setState(gtfCurIndex(def), false)
            opt.target = frame
            opt.onClickCallback = function() gtfApplyRow(def, opt) end   -- eigener Callback, kein Kapern
            table.insert(GoToNextField._settingRows, { def = def, opt = opt })
        end
    end

    pcall(frame.updateAlternatingElements, frame, layout)
    if layout.invalidateLayout then layout:invalidateLayout() end
    dbg(string.format("[GoToNextField] Settings-Inject OK: %d Regler in generalSettingsLayout",
        #GoToNextField._settingRows))
end

function GoToNextField.applySettingsToControls()
    for _, row in ipairs(GoToNextField._settingRows or {}) do
        pcall(row.opt.setState, row.opt, gtfCurIndex(row.def), false)
    end
end

function GoToNextField.harvestSettingsFromControls()
    for _, row in ipairs(GoToNextField._settingRows or {}) do
        gtfApplyRow(row.def, row.opt)
    end
    -- v2.8.3: Karten-Marker sofort an die (evtl. geaenderte) mapLabels-Einstellung anpassen
    pcall(updateMapHotspots, GoToNextField._lastMatches or {})
end

if InGameMenuSettingsFrame ~= nil and InGameMenuSettingsFrame.onFrameOpen ~= nil then
    InGameMenuSettingsFrame.onFrameOpen = Utils.appendedFunction(InGameMenuSettingsFrame.onFrameOpen, function(self)
        if not self.gtfInjected then
            local ok, err = pcall(GoToNextField.injectSettings, self)
            if ok then
                self.gtfInjected = true
            else
                print("[GoToNextField] Settings-Inject FEHLER: " .. tostring(err))
            end
        else
            GoToNextField.applySettingsToControls()
        end
    end)
end

if InGameMenuSettingsFrame ~= nil and InGameMenuSettingsFrame.onFrameClose ~= nil then
    InGameMenuSettingsFrame.onFrameClose = Utils.prependedFunction(InGameMenuSettingsFrame.onFrameClose, function(self)
        pcall(GoToNextField.harvestSettingsFromControls)
    end)
end

-- Konsolen-Fallback + Anzeige (funktioniert IMMER, unabhaengig vom GUI)
function GoToNextField.consoleSettings()
    local s = GoToNextField.settings
    print("[GoToNextField] Einstellungen:")
    print(string.format("  nThreshold = %s kg/ha (Duenger: Feld zeigen wenn N darunter)", tostring(s.nThreshold)))
    print(string.format("  limePh     = %s      (Kalk: Feld zeigen wenn pH darunter, nur PF)", tostring(s.limePh)))
    print(string.format("  stonePct   = %s %%    (Steine: Feld zeigen ab dieser Bedeckung)", tostring(s.stonePct)))
    print(string.format("  careWarnOn = %s      (Pflegereifen-[!]-Warnung an/aus)", tostring(s.careWarnOn)))
    print(string.format("  mapLabels  = %s      (GoTo-Karten-Marker an/aus)", tostring(s.mapLabels)))
    print("  Aendern: gtnfSet <nThreshold|limePh|stonePct|careWarnOn|mapLabels> <wert>")
end
addConsoleCommand("gtnfSettings", "GoTo Einstellungen anzeigen", "consoleSettings", GoToNextField)

function GoToNextField.consoleSet(_, key, value)
    if key == nil or value == nil then
        print("[GoToNextField] Nutzung: gtnfSet <nThreshold|limePh|stonePct|careWarnOn> <wert>")
        return
    end
    local s = GoToNextField.settings
    if key == "careWarnOn" or key == "mapLabels" then
        local v = value:lower()
        s[key] = (v == "1" or v == "true" or v == "an" or v == "on" or v == "ja")
    elseif key == "nThreshold" or key == "limePh" or key == "stonePct" then
        local num = tonumber(value)
        if num == nil then print("[GoToNextField] Wert muss eine Zahl sein") return end
        s[key] = num
    else
        print("[GoToNextField] Unbekannter Schluessel: " .. tostring(key))
        return
    end
    GoToNextField.saveSettings()
    GoToNextField.applySettingsToControls()
    print(string.format("[GoToNextField] %s = %s (gespeichert)", key, tostring(s[key])))
end
addConsoleCommand("gtnfSet", "GoTo Einstellung setzen: gtnfSet <schluessel> <wert>", "consoleSet", GoToNextField)

-- Diagnose: Struktur des Settings-Frames (bei offenem Einstellungsmenue ausfuehren)
function GoToNextField.consoleSettingsDump()
    local frame = g_gui and g_gui.currentlyReloading == nil
        and (g_inGameMenu and g_inGameMenu.pageSettings)
    print("[GoToNextField] === Settings-Frame Diagnose ===")
    if frame == nil then print("[GoToNextField] pageSettings nicht gefunden (g_inGameMenu.pageSettings)") return end
    print("[GoToNextField] generalSettingsLayout = " .. tostring(frame.generalSettingsLayout ~= nil))
    print("[GoToNextField] multiMoneyUnit = " .. tostring(frame.multiMoneyUnit ~= nil)
        .. " parent = " .. tostring(frame.multiMoneyUnit and frame.multiMoneyUnit.parent ~= nil))
    print("[GoToNextField] gtfInjected = " .. tostring(frame.gtfInjected)
        .. " Regler = " .. tostring(#(GoToNextField._settingRows or {})))
    local lay = frame.generalSettingsLayout
    if lay and lay.elements then
        print("[GoToNextField] generalSettingsLayout Kinder: " .. tostring(#lay.elements))
        for i, el in ipairs(lay.elements) do
            if i <= 6 then
                print(string.format("[GoToNextField]   [%d] name=%s typ=%s kinder=%d",
                    i, tostring(el.name), tostring(el.typeName or el.elementType), #(el.elements or {})))
            end
        end
    end
    -- v2.8.1: Tooltip-Mechanik am Waehrungs-Regler offenlegen
    local mm = frame.multiMoneyUnit
    if mm ~= nil then
        print(string.format("[GoToNextField] multiMoneyUnit.toolTip typ=%s wert=%s",
            type(mm.toolTip), tostring(mm.toolTip)))
        local box = mm.parent
        if box and box.elements then
            local function dumpKids(el, depth, pfx)
                for _, c in ipairs(el.elements or {}) do
                    print(string.format("[GoToNextField]   %s%s profil=%s name=%s text=%s tt=%s",
                        pfx, tostring(c.typeName or c.elementType), tostring(c.profile),
                        tostring(c.name), type(c.getText)=="function" and tostring((c:getText())):sub(1,20) or "-",
                        type(c.toolTip)=="string" and tostring(c.toolTip):sub(1,20) or type(c.toolTip)))
                    if depth > 0 then dumpKids(c, depth-1, pfx.."  ") end
                end
            end
            print("[GoToNextField] Waehrungs-Zeile Kinderbaum:")
            dumpKids(box, 2, "  ")
        end
    end
    print("[GoToNextField] === Ende ===")
end
addConsoleCommand("gtnfSettingsDump", "GoTo Settings-Frame Struktur dumpen", "consoleSettingsDump", GoToNextField)

-- Diagnose: Ballen-Dump für BaleLoader-Debugging
function GoToNextField.consoleBaleDump()
    local vehicle = getControlledVehicle and getControlledVehicle()
    print("[GoToNextField] === gsGotoBaleDump ===")

    local loaderObj = nil
    if vehicle then
        local allObjs = getAllObjects(vehicle)
        for _, obj in ipairs(allObjs) do
            if obj.spec_baleLoader then
                loaderObj = obj
                print("[GoToNextField] BaleLoader: " .. tostring(obj.configFileName or "?"))
                print("[GoToNextField]   getBaleTypeByBale: " .. tostring(obj.getBaleTypeByBale ~= nil))
                local spec = obj.spec_baleLoader
                print("[GoToNextField]   baleTypes: " .. tostring(spec.baleTypes ~= nil and #spec.baleTypes or "nil"))
                if spec.baleTypes then
                    for i, bt in ipairs(spec.baleTypes) do
                        print(string.format("[GoToNextField]   bt[%d] isRound=%s diameter=%s width=%s",
                            i, tostring(bt.isRoundBale), tostring(bt.diameter), tostring(bt.width)))
                        -- NEU: alle echten Feldnamen von bt dumpen (kein Raten mehr)
                        print(string.format("[GoToNextField]   bt[%d] ALLE FELDER:", i))
                        for k, v in pairs(bt) do
                            print(string.format("[GoToNextField]     %s (%s) = %s",
                                tostring(k), type(v), type(v) == "table" and "{...}" or tostring(v)))
                        end
                    end
                end
                break
            end
        end
        if not loaderObj then print("[GoToNextField] Kein BaleLoader am Fahrzeug!") end

        -- UAL-Diagnose: echte Werte pro Objekt der Kette (LKW + alle Anbaugeraete)
        -- Zeigt, warum analyzeVehicle() "notConfigured"/"disabled"/Ballenlader entscheidet
        print("[GoToNextField] === UAL-Diagnose (Kettenlaenge: " .. tostring(#allObjs) .. ") ===")
        local foundUAL = false
        for i, obj in ipairs(allObjs) do
            local okName, name = pcall(obj.getFullName, obj)
            name = okName and name or tostring(obj.configFileName or "?")
            local hasUAL = obj.spec_universalAutoload ~= nil
            local hasBL  = obj.spec_baleLoader ~= nil
            print(string.format("[GoToNextField] Obj[%d] %s  spec_baleLoader=%s  spec_universalAutoload=%s",
                i, tostring(name), tostring(hasBL), tostring(hasUAL)))
            if hasUAL then
                foundUAL = true
                local spec = obj.spec_universalAutoload
                -- die Flags, an denen die Erkennung haengt:
                print(string.format("[GoToNextField]     isAutoloadAvailable=%s  autoloadDisabled=%s",
                    tostring(spec.isAutoloadAvailable), tostring(spec.autoloadDisabled)))
                -- was UAL selbst ueber den Trailer-Typ weiss:
                print(string.format("[GoToNextField]     isBaleTrailer=%s  isLogTrailer=%s  isBoxTrailer=%s  isCurtainTrailer=%s",
                    tostring(spec.isBaleTrailer), tostring(spec.isLogTrailer),
                    tostring(spec.isBoxTrailer), tostring(spec.isCurtainTrailer)))
                -- Gurte (Basis fuer getIsValidForAutoload) + Ladezonen:
                local nBelts = "n/a"
                if obj.spec_tensionBelts and obj.spec_tensionBelts.sortedBelts then
                    nBelts = tostring(#obj.spec_tensionBelts.sortedBelts)
                end
                local nLoadArea = (type(spec.loadArea) == "table") and tostring(#spec.loadArea) or tostring(spec.loadArea)
                print(string.format("[GoToNextField]     hasTensionBelts=%s(#%s)  loadArea=%s  hasFillVolume=%s",
                    tostring(spec.hasTensionBelts), nBelts, nLoadArea, tostring(spec.hasFillVolume)))
                -- welchen Zweig wuerde analyzeVehicle() hier nehmen? (v2.7.12-Regel: nicht Holz)
                local verdict
                if not spec.isAutoloadAvailable then
                    verdict = "-> ignoriert (kein Objekt-Autoloader: Bulk/Truck)"
                elseif spec.isLogTrailer then
                    verdict = "-> ignoriert (Holztransporter, isLogTrailer)"
                elseif not spec.autoloadDisabled then
                    verdict = "-> Ballenlader (isBaleLoader=true)"
                else
                    verdict = "-> autoloadState=disabled (ausgeschaltet)"
                end
                print("[GoToNextField]     ANALYSE " .. verdict)
            end
        end
        if not foundUAL then print("[GoToNextField] Kein UAL-Objekt in der Kette (spec_universalAutoload nirgends).") end
    else
        print("[GoToNextField] Kein Fahrzeug gesteuert!")
    end

    -- NEU: itemSystem komplett aufschluesseln, um die echte Ballen-Liste zu finden
    local itemSystem = g_currentMission and g_currentMission.itemSystem
    if not itemSystem then
        print("[GoToNextField] g_currentMission.itemSystem fehlt komplett!")
        return
    end
    print("[GoToNextField] itemSystem ALLE FELDER:")
    for k, v in pairs(itemSystem) do
        local extra = ""
        if type(v) == "table" then
            local n = 0
            for _ in pairs(v) do n = n + 1 end
            extra = string.format(" (Eintraege: %d)", n)
        end
        print(string.format("[GoToNextField]   %s (%s)%s", tostring(k), type(v), extra))
    end

    -- Fallback-Kandidaten der Reihe nach probieren, damit wir trotzdem
    -- so viele Ballen wie moeglich sehen, auch wenn .items falsch war
    local itemsTable = itemSystem.items
    local usedKey = "items"
    if not itemsTable or type(itemsTable) ~= "table" then
        for _, candidate in ipairs({"itemsById", "objects", "itemList", "allItems"}) do
            if type(itemSystem[candidate]) == "table" then
                itemsTable = itemSystem[candidate]
                usedKey = candidate
                break
            end
        end
    end
    if not itemsTable then
        print("[GoToNextField] Keine brauchbare Ballen-Liste in itemSystem gefunden (auch nicht ueber Fallback-Kandidaten)!")
        return
    end
    print("[GoToNextField] Nutze itemSystem." .. usedKey .. " als Ballen-Liste")

    local count = 0
    for _, item in pairs(itemsTable) do
        local bale = item.object or item
        if bale and bale.nodeId then
            local isBaleObj = false
            if bale.isa then
                local ok, res = pcall(function() return bale:isa(Bale) end)
                isBaleObj = ok and res == true
            end
            if not isBaleObj then isBaleObj = (bale.getFillType ~= nil) end
            if isBaleObj then
                count = count + 1
                local fits = "kein loaderObj"
                if loaderObj and loaderObj.getBaleTypeByBale then
                    local ok, bt = pcall(loaderObj.getBaleTypeByBale, loaderObj, bale)
                    fits = (ok and bt ~= nil) and "JA" or ("NEIN ok="..tostring(ok))
                elseif loaderObj then
                    fits = "getBaleTypeByBale fehlt!"
                end
                local ok2, x, _, z = pcall(getWorldTranslation, bale.nodeId)
                local fl = bale.getFillType and bale:getFillType() or "?"
                print(string.format("[GoToNextField] Ballen#%d isRoundbale=%s ft=%s fits=%s pos=%.0f/%.0f",
                    count, tostring(bale.isRoundbale), tostring(fl), fits, ok2 and x or 0, ok2 and z or 0))
                if count >= 10 then print("[GoToNextField] (max 10)") break end
            end
        end
    end
    print("[GoToNextField] Ballen total: " .. count)
    print("[GoToNextField] === Ende ===")
end
addConsoleCommand("gsGotoBaleDump", "GoToNextField Ballen-Diagnose", "consoleBaleDump", GoToNextField)

-- ============================================================
-- v2.7.17: Feld-/Wachstums-Diagnose. Zeigt pro eigenem Feld die ECHTEN
-- Frucht-/Feldwerte, damit Nenner-Frage (numFoliageStates vs. Wachstumsphasen)
-- und Striegel-Frage (weedState) ohne Raten geklaert werden koennen.
-- ============================================================
function GoToNextField.consoleFieldDump()
    print("[GoToNextField] === Feld-Diagnose (gtnfFieldDump) ===")

    -- Gespann-Raeder: Pflegereifen-Status pro Rad zaehlen
    local vehicle = getControlledVehicle()
    if vehicle then
        local total, care, nonCare, noDestr = 0, 0, 0, 0
        for _, obj in ipairs(getAllObjects(vehicle)) do
            local sw = obj.spec_wheels
            if sw and sw.wheels then
                for _, wheel in pairs(sw.wheels) do
                    total = total + 1
                    local dd = wheel.destruction
                    if dd == nil then noDestr = noDestr + 1
                    elseif dd.isCareWheel then care = care + 1
                    else nonCare = nonCare + 1 end
                end
            end
        end
        print(string.format("[GoToNextField] Gespann-Raeder: %d gesamt | Pflege=%d | zerstoerend=%d | ohne-destruction=%d",
            total, care, nonCare, noDestr))
    else
        print("[GoToNextField] Kein Fahrzeug gesteuert (Raeder-Check uebersprungen)")
    end

    local fruitDestrOn = (g_currentMission and g_currentMission.missionInfo
        and g_currentMission.missionInfo.fruitDestruction) == true
    print("[GoToNextField] Setting fruitDestruction = " .. tostring(fruitDestrOn))

    local myFarmId = GoToNextField.myFarmId
    if myFarmId == nil and g_currentMission and g_currentMission.getFarmId then
        local ok, fid = pcall(g_currentMission.getFarmId, g_currentMission)
        if ok then myFarmId = fid end
    end

    local n = 0
    for flId, farmland in pairs(g_farmlandManager.farmlands) do
        if farmland.farmId == myFarmId and farmland.field then
            local fieldNum = farmland.field.fieldId
                          or (farmland.id ~= nil and farmland.id)
                          or flId
            local fx, fz = farmland.field:getIndicatorPosition()
            local ok, state = pcall(farmland.field.getFieldState, farmland.field)
            if ok and state then
                state:update(fx, fz)
                local fi = state.fruitTypeIndex
                local gs = state.growthState
                local fname   = "-"
                local nfs, numGrowth = "-", "-"
                local minHarv, maxHarv = "-", "-"
                local withered, cut = "-", "-"
                local minWDS, maxWDS, wdsSet = "-", "-", "-"
                local maxWeed, maxWeedHoe = "-", "-"
                if fi and fi > 0 then
                    local d = g_fruitTypeManager and g_fruitTypeManager:getFruitTypeByIndex(fi)
                    if d then
                        fname     = tostring(d.name)
                        nfs       = tostring(d.numFoliageStates)
                        numGrowth = tostring(d.numGrowthStates)
                        minHarv   = tostring(d.minHarvestingGrowthState)
                        maxHarv   = tostring(d.maxHarvestingGrowthState)
                        withered  = tostring(d.witheredState)
                        cut       = tostring(d.cutState)
                        minWDS    = tostring(d.minWheelDestructionState)
                        maxWDS    = tostring(d.maxWheelDestructionState)
                        wdsSet    = tostring(d.wheelDestructionState)
                        maxWeed   = tostring(d.maxWeederState)
                        maxWeedHoe= tostring(d.maxWeederHoeState)
                    end
                end
                n = n + 1
                print(string.format("[GoToNextField] #%s Frucht=%s gs=%s | numFoliage=%s numGrowth=%s harv=%s..%s withered=%s cut=%s | WDS=%s..%s(set=%s) | weeder max=%s hoe=%s | ground=%s weed=%s plow=%s spray=%s lime=%s",
                    tostring(fieldNum), fname, tostring(gs),
                    nfs, numGrowth, minHarv, maxHarv, withered, cut,
                    minWDS, maxWDS, wdsSet, maxWeed, maxWeedHoe,
                    tostring(state.groundType), tostring(state.weedState),
                    tostring(state.plowLevel), tostring(state.sprayLevel), tostring(state.limeLevel)))
            end
        end
    end
    print("[GoToNextField] Felder gesamt: " .. n)
    print("[GoToNextField] === Ende ===")
end
addConsoleCommand("gtnfFieldDump", "GoToNextField Feld-/Wachstums-Diagnose", "consoleFieldDump", GoToNextField)

print("[GoToNextField] Mod geladen v1.0.0.0 - Shift+N (kurz=toggle, lang=Auswahlmodus)")

-- ============================================================
--  g_farmCore Export (fuer FarmAssistant / Dachmod)
--  Kein Hard-Dependency: dieser Mod funktioniert genauso ohne
--  FarmCore-Mod installiert.
-- ============================================================
g_farmCore = g_farmCore or { modules = {} }
g_farmCore.modules.gotoNextField = {
    getExcluded = function() return GoToNextField.excluded end,
    getVersion  = function() return GoToNextField.VERSION end,
}
