-- rollback dupe https://rathack.gay
-- modified by meimeivro

local script = [==[
local target = getgenv().Item
local targetamount = tonumber(getgenv().ItemAmount) or 0
local phase, queued = ...
phase = phase or "merge"

if type(target) ~= "string" or target == "" then
    error("Missing configuration: set getgenv().Item to a non-empty item name before running the script")
end
if phase ~= "merge" and phase ~= "deposit" then
    error("Invalid phase: expected 'merge' or 'deposit', got " .. tostring(phase))
end
if targetamount < 0 then
    error("Invalid configuration: getgenv().ItemAmount cannot be negative")
end

local function waitUntil(description, predicate, timeout)
    local started = os.clock()
    timeout = timeout or 10
    repeat
        local ok, result = pcall(predicate)
        if not ok then
            error("Error while waiting for " .. description .. ": " .. tostring(result))
        end
        if result then
            return true
        end
        task.wait(0.05)
    until os.clock() - started >= timeout
    error("Timed out waiting for " .. description .. " after " .. tostring(timeout) .. " seconds")
end

local function getChild(parent, name, timeout)
    local child = parent:WaitForChild(name, timeout or 15)
    if not child then
        error("Timed out waiting for " .. parent:GetFullName() .. "." .. name)
    end
    return child
end

local function invokeServerWithTimeout(remote, description, arguments, timeout)
    local completed, outcome = false, nil
    task.spawn(function()
        local ok, result = pcall(function()
            return remote:InvokeServer(arguments)
        end)
        outcome = { ok, result }
        completed = true
    end)
    waitUntil(description, function() return completed end, timeout or 15)
    if not outcome[1] then
        error(description .. " failed: " .. tostring(outcome[2]))
    end
    return outcome[2]
end

local function findEmptySlot(container)
    local capacity, prefix
    for attributeName, value in pairs(container:GetAttributes()) do
        if type(value) == "number" then
            capacity, prefix = math.floor(value), tostring(attributeName)
            break
        end
    end
    if not capacity or capacity <= 0 or not prefix then
        return nil, nil
    end
    local used = {}
    for _, child in ipairs(container:GetChildren()) do
        local slot = child:GetAttribute("Slot")
        if slot ~= nil then used[slot] = true end
    end
    for index = 1, capacity do
        local candidate = prefix .. index
        if not used[candidate] then
            return container, candidate
        end
    end
    return nil, nil
end

waitUntil("Roblox game load", function() return game:IsLoaded() end, 60)

local replicatedstorage = game:GetService("ReplicatedStorage")
local playersFolder = replicatedstorage:WaitForChild("Players", 30)
if not playersFolder then error("ReplicatedStorage.Players did not appear within 30 seconds") end

local localplayer = game:GetService("Players").LocalPlayer
if not localplayer then
    waitUntil("LocalPlayer", function()
        localplayer = game:GetService("Players").LocalPlayer
        return localplayer ~= nil
    end, 30)
end

local player
local refreshed = false
local start = os.clock()
local playerTimeout = queued and 90 or 30
while os.clock() - start < playerTimeout do
    task.wait(0.2)
    local p = playersFolder:FindFirstChild(localplayer.Name)
    local status = p and p:FindFirstChild("Status")
    local ds = status and status:FindFirstChild("DataStore")
    if p then
        if (player and p ~= player) or (ds and ds:GetAttribute("TryingToLeave")) then
            refreshed = true
        end
        player = p
        if ds and ds:GetAttribute("AllDataStoresLoaded") and not ds:GetAttribute("TryingToLeave") then
            if refreshed or not queued then break end
        end
    else
        if player then refreshed = true end
        player = nil
    end
end

if not player then
    error("Player data did not load: player entry was not found in ReplicatedStorage.Players")
end
local status = player:FindFirstChild("Status")
local datastore = status and status:FindFirstChild("DataStore")
if not datastore or not datastore:GetAttribute("AllDataStoresLoaded") or datastore:GetAttribute("TryingToLeave") then
    error("Player data did not finish loading before the timeout")
end
local inventory = getChild(player, "Inventory", 15)
local vaultStorage = getChild(player, "VaultStorage", 15)
local vault = getChild(vaultStorage, "Inventory", 15)
local remotes = getChild(replicatedstorage, "Remotes", 15)
local inventorymove = getChild(remotes, "InventoryMove", 15)
local vendor = getChild(remotes, "Vendor", 15)
local teleportservice = game:GetService("TeleportService")
local itemsList = replicatedstorage:WaitForChild("ItemsList", 15)
if not itemsList then error("ReplicatedStorage.ItemsList was not available") end
local targetItem = itemsList:FindFirstChild(target)
if not targetItem then error("Item not found in ReplicatedStorage.ItemsList: " .. target) end
local itemprops = targetItem:FindFirstChild("ItemProperties")
if not itemprops then error("ItemProperties folder missing for item: " .. target) end
local stacksize = tonumber(itemprops:GetAttribute("StackSize"))
if not stacksize or stacksize <= 0 then
    warn("No valid StackSize attribute found for " .. target .. "; stack merging will be skipped")
    stacksize = nil
end
task.wait(0.5)

if phase == "merge" then
    local moved = 0
    while true do
        local vitem = vault:FindFirstChild(target)
        if not vitem then break end
        local vamt = tonumber(vitem:GetAttribute("Amount")) or 0
        local placed = false
        if stacksize and vamt > 0 then
            for _, f in pairs(inventory:GetDescendants()) do
                if f.Name == "Inventory" and f.Parent.Name ~= "Bandoiler" then
                    for _, item in pairs(f:GetChildren()) do
                        if item.Name == target and (tonumber(item:GetAttribute("Amount")) or 0) + vamt <= stacksize then
                            local fromfolder, fromslot = vitem.Parent, vitem:GetAttribute("Slot")
                            local tofolder, toslot = item.Parent, item:GetAttribute("Slot")
                            inventorymove:FireServer(fromslot, toslot, fromfolder, tofolder)
                            waitUntil("vault item merge", function() return vitem.Parent ~= fromfolder or (tonumber(vitem:GetAttribute("Amount")) or 0) <= 0 end, 10)
                            moved += vamt
                            placed = true
                            break
                        end
                    end
                end
                if placed then break end
            end
        end
        if not placed then
            local folder, slot
            for _, f in ipairs(inventory:GetDescendants()) do
                if f.Name == "Inventory" and f.Parent and f.Parent.Name ~= "Bandoiler" then
                    local candidateFolder, candidateSlot = findEmptySlot(f)
                    if candidateSlot then folder, slot = candidateFolder, candidateSlot break end
                end
            end
            if not slot then print("inventory full") return end
            local fromfolder, fromslot = vitem.Parent, vitem:GetAttribute("Slot")
            inventorymove:FireServer(fromslot, slot, fromfolder, folder)
            waitUntil("moving vault item into inventory", function() return vitem.Parent == folder and vitem:GetAttribute("Slot") == slot end, 10)
            moved += vamt > 0 and vamt or 1
        end
    end
    print("merged", moved, target)

    local total = 0
    for _, d in pairs(inventory:GetDescendants()) do
        if d.Name == target then total += tonumber(d:GetAttribute("Amount")) or 1 end
    end
    for _, c in pairs(vault:GetChildren()) do
        if c.Name == target then total += tonumber(c:GetAttribute("Amount")) or 1 end
    end
    print("total", total)
    if targetamount > 0 and total >= targetamount then
        print("done")
        return
    end
end

local folders = {}
for _, d in pairs(inventory:GetDescendants()) do
    if d.Name == "Inventory" then folders[#folders + 1] = d end
end
local root, first
for _, f in pairs(folders) do
    if f.Parent and (f.Parent.Name ~= "Bandoiler" or f.Parent.Parent == inventory) then
        for _, c in pairs(f:GetChildren()) do
            if c.Name == "Bandoiler" then
                local sub = c:FindFirstChild("Inventory")
                if sub and sub:FindFirstChild("Bandoiler") then root = c break end
                first = first or c
            end
        end
        if root then break end
    end
end
local node = root or first
local depth, chainset, lastnode, loose = 0, {}, nil, {}
while node do
    depth += 1
    chainset[node] = true
    lastnode = node
    local sub = node:FindFirstChild("Inventory")
    node = sub and sub:FindFirstChild("Bandoiler")
end
for _, f in pairs(folders) do
    for _, c in pairs(f:GetChildren()) do
        local sub = c:FindFirstChild("Inventory")
        if c.Name == "Bandoiler" and not chainset[c] and sub and #sub:GetChildren() == 0 then loose[#loose + 1] = c end
    end
end
print("setup", depth, #loose)

while depth < 70 or #loose < 5 do
    local item
    if depth < 70 and #loose > 0 then
        item = table.remove(loose, 1)
    else
        local before = {}
        for _, d in pairs(inventory:GetDescendants()) do
            if d.Name == "Bandoiler" then before[d] = true end
        end
        local vendorObject = workspace:FindFirstChild("Blaze", true)
        if not vendorObject then error("Could not find the Blaze vendor in Workspace") end
        invokeServerWithTimeout(vendor, "Bandoiler vendor purchase", {
            Vendor = vendorObject,
            Action = "Selling",
            ItemName = "Bandoiler"
        }, 15)
        local t = os.clock()
        repeat
            task.wait(0.05)
            for _, d in pairs(inventory:GetDescendants()) do
                if d.Name == "Bandoiler" and not before[d] then item = d break end
            end
        until item or os.clock() - t > 2
        if not item then return end
    end
    if depth < 70 then
        if lastnode then
            local folder = lastnode:FindFirstChild("Inventory")
            if not folder then error("Nested Inventory folder missing under the previous Bandoiler") end
            inventorymove:FireServer(item:GetAttribute("Slot"), "ChestRig1", item.Parent, folder)
            waitUntil("moving Bandoiler into nested inventory", function() return item.Parent == folder and item:GetAttribute("Slot") == "ChestRig1" end, 10)
        end
        lastnode = item
        depth += 1
    else
        loose[#loose + 1] = item
    end
end

if not lastnode then
    error("Could not build the required Bandoiler chain")
end

local nextphase = "deposit"
if phase == "deposit" then
    local total = 0
    for _, d in pairs(inventory:GetDescendants()) do
        if d.Name == target then total += tonumber(d:GetAttribute("Amount")) or 1 end
    end
    for _, c in pairs(vault:GetChildren()) do
        if c.Name == target then total += tonumber(c:GetAttribute("Amount")) or 1 end
    end
    local need = targetamount > 0 and math.max(0, targetamount - total) or nil

    local moved = 0
    for _, f in pairs(inventory:GetDescendants()) do
        if f.Name == "Inventory" then
            for _, item in pairs(f:GetChildren()) do
                if item.Name == target and (not need or moved < need) then
                    local _, slot = findEmptySlot(vault)
                    if not slot then print("vault full") return end
                    local amt = tonumber(item:GetAttribute("Amount")) or 0
                    if stacksize and amt > 0 then
                        local moveamt = need and math.min(amt, need - moved) or amt
                        if moveamt < amt then
                            inventorymove:FireServer(item:GetAttribute("Slot"), slot, item.Parent, vault, moveamt)
                            waitUntil("partial item deposit", function() return (tonumber(item:GetAttribute("Amount")) or 0) <= amt - moveamt end, 10)
                        else
                            inventorymove:FireServer(item:GetAttribute("Slot"), slot, item.Parent, vault)
                            waitUntil("moving item into vault", function() return item.Parent == vault and item:GetAttribute("Slot") == slot end, 10)
                        end
                        moved += moveamt
                    else
                        inventorymove:FireServer(item:GetAttribute("Slot"), slot, item.Parent, vault)
                        waitUntil("moving item into vault", function() return item.Parent == vault and item:GetAttribute("Slot") == slot end, 10)
                        moved += amt > 0 and amt or 1
                    end
                end
            end
        end
    end
    print("deposited", moved, target)

    for i = 1, 5 do
        local looseItem = loose[i]
        if not looseItem then error("Not enough loose Bandoiler items to complete the five-item chain") end
        local folder = lastnode and lastnode:FindFirstChild("Inventory")
        if not folder then error("Nested Inventory folder missing while extending the Bandoiler chain") end
        inventorymove:FireServer(looseItem:GetAttribute("Slot"), "ChestRig1", looseItem.Parent, folder)
        waitUntil("moving loose Bandoiler into nested inventory", function() return looseItem.Parent == folder and looseItem:GetAttribute("Slot") == "ChestRig1" end, 10)
        lastnode = looseItem
    end

    nextphase = "merge"
end

task.spawn(function()
    task.wait(1)
    if type(queue_on_teleport) ~= "function" then
        error("queue_on_teleport is unavailable in this execution environment")
    end
    if type(readfile) ~= "function" then
        error("readfile is unavailable in this execution environment")
    end
    queue_on_teleport(string.format('loadstring(readfile(%q))(%q, true)', "dupe.lua", nextphase))
    teleportservice:Teleport(game.PlaceId, localplayer)
end)

]==]
writefile("dupe.lua", script)
loadstring(script)(...)
