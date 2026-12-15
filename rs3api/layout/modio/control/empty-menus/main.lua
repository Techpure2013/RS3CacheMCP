-- control: subscribes to every event and does nothing
for _, ev in ipairs({ "ChatMessage", "ContentLayerReady", "Draw", "EntityDraw", "GameStateChanged",
    "GrandExchangeOfferUpdated", "InventoryAdded", "InventoryRemoved", "InventoryUpdated", "KeyDown", "KeyTyped",
    "KeyUp", "LocAdded", "LocAnimation", "LocCustomised", "LocRemoved", "Logic", "MiniMenuClosed",
    "MiniMenuEntryAdded", "MiniMenuEntrySelected", "MiniMenuOpened", "MiniMenuReady", "NPCEntityAdded",
    "NPCEntityRemoved", "ObjStackEntityAdded", "ObjStackEntityChanged", "ObjStackEntityRemoved",
    "OptionalDependencyChanged", "OptionalPermissionChanged", "PlayerEntityAdded", "PlayerEntityRemoved",
    "RegionCreated", "RunEnergyTransmit", "RunWeightTransmit", "ServerLogic", "SettingsLayerReady",
    "SkillTransmit", "VarTransmit", "WindowFocusChanged", "WindowSizeChanged", "WorldCreated" }) do
    Event[ev].Subscribe("control", function() end)
end
