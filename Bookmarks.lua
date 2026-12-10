local Nav = Navigator
local Bookmarks = Nav.Bookmarks or {
    hasRunFixup = false
}

local NOTE_DIALOG_NAME = "NAVIGATOR_EDIT_BOOKMARK_NOTE"
local GAMEPAD_NOTE_DIALOG_NAME = "NAVIGATOR_GAMEPAD_EDIT_BOOKMARK_NOTE"
local MAX_NOTE_LENGTH = 200

-- Gamepad dialog state: the note text as typed so far (kept in step with the edit box,
-- as the game's own note dialog does) and the edit box control itself
local gamepadNoteText = ""
local gamepadNoteEditBox = nil

local function getDialogText(dialog)
    if ZO_Dialogs_GetEditBoxText then
        return ZO_Dialogs_GetEditBoxText(dialog)
    end
    local editBox = dialog:GetNamedChild("EditBox")
    return editBox and editBox:GetText() or ""
end

--- Registers the (keyboard) dialog used to add or edit a bookmark's note
function Bookmarks:RegisterNoteDialog()
    ZO_Dialogs_RegisterCustomDialog(NOTE_DIALOG_NAME, {
        canQueue = true,
        title = { text = NAVIGATOR_NOTE_DIALOG_TITLE },
        mainText = { text = NAVIGATOR_NOTE_DIALOG_TEXT },
        editBox = {
            textType = TEXT_TYPE_ALL,
            specialCharacters = {},
            maxInputCharacters = MAX_NOTE_LENGTH,
        },
        buttons = {
            {
                keybind = "DIALOG_PRIMARY",
                text = SI_DIALOG_ACCEPT,
                callback = function(dialog)
                    local node = dialog.data and dialog.data.node
                    if node then
                        Bookmarks:setNote(node, getDialogText(dialog))
                        zo_callLater(function() Nav.callback:FireCallbacks("Refresh") end, 10)
                    end
                end,
            },
            {
                keybind = "DIALOG_NEGATIVE",
                text = SI_DIALOG_CANCEL,
            },
        },
    })
end

--- Registers the gamepad version of the note dialog. It follows the layout of the game's own
--- "edit note" dialog: a text field entry, then a Save entry.
function Bookmarks:RegisterGamepadNoteDialog()
    local function releaseDialog()
        ZO_Dialogs_ReleaseDialogOnButtonPress(GAMEPAD_NOTE_DIALOG_NAME)
    end

    local function focusEditBox()
        if gamepadNoteEditBox then
            gamepadNoteEditBox:TakeFocus()
        end
    end

    local function saveNote(dialog)
        local node = dialog.data and dialog.data.node
        if node then
            -- Prefer what the edit box holds; fall back to the text remembered from the box's
            -- change events in case the box has been emptied in the meantime
            local text = gamepadNoteEditBox and gamepadNoteEditBox:GetText() or ""
            if text == "" then
                text = gamepadNoteText
            end
            Bookmarks:setNote(node, text)
        end
        releaseDialog()
        zo_callLater(function() Nav.callback:FireCallbacks("Refresh") end, 10)
    end

    ZO_Dialogs_RegisterCustomDialog(GAMEPAD_NOTE_DIALOG_NAME, {
        gamepadInfo = {
            dialogType = GAMEPAD_DIALOGS.PARAMETRIC,
        },
        canQueue = true,
        blockDialogReleaseOnPress = true, -- Cancel and Save release the dialog themselves
        title = { text = NAVIGATOR_NOTE_DIALOG_TITLE },
        mainText = { text = NAVIGATOR_NOTE_DIALOG_TEXT },
        setup = function(dialog)
            dialog:setupFunc()
        end,
        parametricList = {
            {
                template = "ZO_Gamepad_GenericDialog_Parametric_TextFieldItem",
                templateData = {
                    nameField = true,
                    textChangedCallback = function(control)
                        gamepadNoteText = control:GetText()
                    end,
                    callback = focusEditBox,
                    setup = function(control, data, selected)
                        if control.highlight then
                            control.highlight:SetHidden(not selected)
                        end
                        local editBox = control.editBoxControl
                        if editBox then
                            gamepadNoteEditBox = editBox
                            editBox.textChangedCallback = data.textChangedCallback
                            editBox:SetMaxInputChars(MAX_NOTE_LENGTH)
                            -- The list can set this entry up again at any time, so always
                            -- put back what has been typed so far
                            editBox:SetText(gamepadNoteText)
                        end
                    end,
                },
            },
            {
                template = "ZO_GamepadMenuEntryTemplate",
                templateData = {
                    text = GetString(SI_DIALOG_ACCEPT),
                    setup = ZO_SharedGamepadEntry_OnSetup,
                    callback = saveNote,
                    visible = true,
                },
            },
        },
        buttons = {
            {
                -- Runs the callback of the highlighted entry: start typing, or save
                keybind = "DIALOG_PRIMARY",
                text = SI_GAMEPAD_SELECT_OPTION,
                callback = function(dialog)
                    local data = dialog.entryList:GetTargetData()
                    if data and data.callback then
                        data.callback(dialog)
                    end
                end,
            },
            {
                keybind = "DIALOG_NEGATIVE",
                text = SI_DIALOG_CANCEL,
                callback = releaseDialog,
            },
        },
    })
end

function Bookmarks:init()
    Nav.saved.bookmarks = Nav.saved.bookmarks or {}
    self:RegisterNoteDialog()
    -- Guarded so that a problem with the gamepad dialog can never stop the add-on from loading
    local ok, err = pcall(function() self:RegisterGamepadNoteDialog() end)
    if not ok then
        Nav.logWarning("Bookmarks:init: gamepad note dialog not registered: %s", tostring(err))
    end
end

function Bookmarks:getIndex(node)
    if not self.hasRunFixup then self:FixUp() end

    local list = Nav.saved.bookmarks

    if node.questIndex then
        return nil
    elseif node.nodeIndex then
        local nodeIndex = node.nodeIndex
        if nodeIndex == 211 or nodeIndex == 212 then
            -- Always refer to The Harborage as index 210
            nodeIndex = 210
        end
        for i = 1, #list do
            if nodeIndex == list[i].nodeIndex then
                return i
            end
        end
    elseif node.poiIndex then
        for i = 1, #list do
            if list[i].poi and node.poiIndex == list[i].poi.poiIndex and node.zoneId == list[i].poi.zoneId then
                return i
            end
        end
    elseif node.playerHouse then
        local userID = node.playerHouse
        for i = 1, #list do
            if userID == list[i].playerHouse then
                return i
            end
        end
    elseif node.keepId then
        local keepId = node.keepId
        for i = 1, #list do
            if keepId == list[i].keepId then
                return i
            end
        end
    elseif node.zoneId and not node.keepId then
        local zoneId = node.zoneId
        for i = 1, #list do
            if zoneId == list[i].zoneId and not list[i].poiIndex and not list[i].keepId then
                return i
            end
        end
    end
    return nil
end

function Bookmarks:add(entry)
    if not self.hasRunFixup then self:FixUp() end

    if entry.nodeIndex and (entry.nodeIndex == 211 or entry.nodeIndex == 212) then
        -- Always store The Harborage as index 210
        entry.nodeIndex = 210
    end

    table.insert(Nav.saved.bookmarks, entry)
end

function Bookmarks:remove(node)
    if not self.hasRunFixup then self:FixUp() end

    local i = self:getIndex(node)
    if i then
        table.remove(Nav.saved.bookmarks, i)
    end
end


function Bookmarks:contains(node)
    if not self.hasRunFixup then self:FixUp() end

    return self:getIndex(node) ~= nil
end

--- Returns the note attached to a bookmarked node, or nil if it has none
function Bookmarks:getNote(node)
    local i = self:getIndex(node)
    local entry = i and Nav.saved.bookmarks[i]
    if entry and entry.note and entry.note ~= "" then
        return entry.note
    end
    return nil
end

--- Sets (or, given empty text, clears) the note on a bookmarked node.
--- Returns false if the node isn't bookmarked.
function Bookmarks:setNote(node, text)
    local i = self:getIndex(node)
    if not i then
        return false
    end
    text = Nav.Utils.trim(text or "")
    if text == "" then
        text = nil
    end
    Nav.saved.bookmarks[i].note = text
    return true
end

--- Opens the add/edit note dialog for a bookmarked node
function Bookmarks:ShowNoteDialog(node)
    if not self:contains(node) then
        Nav.logWarning("Bookmarks:ShowNoteDialog: '%s' is not a bookmark", tostring(node.name))
        ZO_Alert(UI_ALERT_CATEGORY_ERROR, SOUNDS.NEGATIVE_CLICK, GetString(NAVIGATOR_NOTE_NOT_BOOKMARKED))
        return
    end
    local existingNote = self:getNote(node) or ""

    if IsInGamepadPreferredMode() then
        gamepadNoteText = existingNote
        gamepadNoteEditBox = nil
        -- Make sure an earlier, unfinished note dialog can't stop this one from appearing
        ZO_Dialogs_ReleaseDialog(GAMEPAD_NOTE_DIALOG_NAME)
        -- Slight delay: this is normally called from the gamepad Actions dialog, which is still closing.
        -- (Deliberately not in a pcall, so a problem is reported with a full stack trace.)
        zo_callLater(function()
            ZO_Dialogs_ShowGamepadDialog(GAMEPAD_NOTE_DIALOG_NAME, { node = node },
                    { mainTextParams = { node:GetName() } })
        end, 50)
        return
    end

    ZO_Dialogs_ShowDialog(NOTE_DIALOG_NAME, { node = node }, {
        mainTextParams = { node:GetName() },
        initialEditText = existingNote,
    })
end

function Bookmarks:Move(node, offset)
    if not self.hasRunFixup then self:FixUp() end

    local index = self:getIndex(node) --node = Nav.saved.bookmarks[index]
    if index then
        -- Move the saved entry itself (not the node), so any note travels with it
        local list = Nav.saved.bookmarks
        local entry = table.remove(list, index)
        table.insert(list, index + offset, entry)
    else
        Nav.logWarning("Bookmarks:Move: can't find index for '%s'", node.name)
    end
end

function Bookmarks:getBookmarks()
    if not self.hasRunFixup then self:FixUp() end

    local list = Nav.saved.bookmarks
    local results = {}

    for i = 1, #list do
        local entry = list[i]
        if entry.nodeIndex then
            local nodeIndex = entry.nodeIndex
            if nodeIndex and Nav.Locations:IsHarborage(nodeIndex) then
                nodeIndex = Nav.Locations:GetHarborage()
            end
            local node = Nav.Locations:GetNode(nodeIndex, true)
            table.insert(results, node)
        elseif entry.poi then
            local node = Nav.Locations:GetPOI(entry.poi.zoneId, entry.poi.poiIndex, true)
            --Nav.log("Bookmarks:getBookmarks(%d): zone %d poi %d -> %s", i, entry.poi.zoneId or -1, entry.poi.poiIndex or -1, node and "found" or "missing")
            table.insert(results, node)
        elseif entry.zoneId then
            local zone = Nav.Locations:getZone(entry.zoneId)
            if zone then
                local node = Nav.Utils.shallowCopy(zone)
                node.mapId = entry.mapId
                table.insert(results, node)
            end
        elseif entry.playerHouse then -- Travel to primary residence
            local node = Nav.PlayerHouseNode:New({
                name = entry.playerHouse,
                userID = entry.playerHouse,
                playerHouse = entry.playerHouse, -- lets getIndex() find this bookmark again
                suffix = entry.nickname and zo_strformat(GetString(SI_TOOLTIP_COLLECTIBLE_NICKNAME), entry.nickname)
                                         or GetString(SI_HOUSING_PRIMARY_RESIDENCE_HEADER),
                known = true
            })
            table.insert(results, node)
        end
    end

    return results
end

--- Update the saved bookmarks table to fix key names and remove unrecognisable entries
function Bookmarks:FixUp()
    local i = 1
    while i <= #Nav.saved.bookmarks do
        local entry = Nav.saved.bookmarks[i]

        if entry.userID and entry.action == "house" then
            -- Other player's house - recreate
            Nav.saved.bookmarks[i] = { playerHouse = entry.userID, note = entry.note }
            i = i + 1
        elseif entry.zoneId and entry.poiIndex then
            -- POI - recreate
            Nav.saved.bookmarks[i] = { poi = { zoneId = entry.zoneId, poiIndex = entry.poiIndex }, note = entry.note }
            i = i + 1
        elseif (entry.zoneId and Nav.Locations:getZone(entry.zoneId)) or
                (entry.nodeIndex and Nav.Locations:GetNode(entry.nodeIndex, true)) or
                entry.keepId or
                entry.playerHouse or
                (entry.poi and Nav.Locations:GetPOI(entry.poi.zoneId, entry.poi.poiIndex, true)) then
            -- Existing recognised node
            i = i + 1
        else
            -- Unrecognised entry - remove!
            Nav.log("Bookmarks:FixUp(%d): unknown!", i)
            table.remove(Nav.saved.bookmarks, i)
        end
    end

    self.hasRunFixup = true
end

Nav.Bookmarks = Bookmarks