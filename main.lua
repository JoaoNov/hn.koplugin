--[[
Hacker News for KOReader: a refresh builds an EPUB digest of an HN feed, which is then
read in KOReader's own reader. See docs/design.md.

This file is the KOReader glue: menu, settings, network, progress and cancelling, and
opening and deleting files. The rest lives in hackernews/, as plain Lua that gets these
services passed in.
]]
local Archiver = require("ffi/archiver")
local ConfirmBox = require("ui/widget/confirmbox")
local DataStorage = require("datastorage")
local FileManager = require("apps/filemanager/filemanager")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local NetworkMgr = require("ui/network/manager")
local SpinWidget = require("ui/widget/spinwidget")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local ffiUtil = require("ffi/util")
local filemanagerutil = require("apps/filemanager/filemanagerutil")
local http = require("socket.http")
local lfs = require("libs/libkoreader-lfs")
local ltn12 = require("ltn12")
local logger = require("logger")
local rapidjson = require("rapidjson")
local socket = require("socket")
local socketutil = require("socketutil")
local _ = require("gettext")
local N_ = _.ngettext
local T = ffiUtil.template

local config = require("hackernews/config")
local digest = require("hackernews/digest")
local library = require("hackernews/library")
local readeck = require("hackernews/readeck")
local source = require("hackernews/source")

-- HTTP GET. Returns the body, or nil and an error.
local function http_get(url)
    local sink = {}
    socketutil:set_timeout(socketutil.FILE_BLOCK_TIMEOUT, socketutil.FILE_TOTAL_TIMEOUT)
    local code, headers, status = socket.skip(1, http.request{
        url = url,
        sink = socketutil.table_sink(sink),
    })
    socketutil:reset_timeout()
    if not headers then return nil, tostring(code) end -- no response; `code` is the reason
    if code ~= 200 then return nil, status end
    return table.concat(sink)
end

local function http_request(request)
    socketutil:set_timeout(socketutil.FILE_BLOCK_TIMEOUT, socketutil.FILE_TOTAL_TIMEOUT)
    local code, headers = socket.skip(1, http.request(request))
    socketutil:reset_timeout()
    return code, headers
end

-- Runs http_get in a subprocess, which a tap on `trap_widget` kills (design D9).
local function fetch_cancellable(url, trap_widget)
    local completed, body, err = Trapper:dismissableRunInSubprocess(function()
        return http_get(url)
    end, trap_widget)
    if not completed then return nil, digest.CANCELLED end
    if body == nil and err == nil then err = "no response" end -- the subprocess died
    return body, err
end

-- Full HTTP response in the Trapper coroutine (not subprocess), so Readeck's bookmark-id
-- and Location headers survive; returns code, headers, body, or nil,nil,nil,err.
local function http_request_body(request)
    local sink = {}
    request.sink = socketutil.table_sink(sink)
    socketutil:set_timeout(socketutil.FILE_BLOCK_TIMEOUT, socketutil.FILE_TOTAL_TIMEOUT)
    local code, headers, status = socket.skip(1, http.request(request))
    socketutil:reset_timeout()
    if not headers then return nil, nil, nil, tostring(code) end
    return code, headers, table.concat(sink), nil
end

local function find_feed(id)
    for _, feed in ipairs(config.feeds) do
        if feed.id == id then return feed end
    end
end

local HackerNews = WidgetContainer:extend{
    name = "hn", -- KOReader names plugins after their folder, hn.koplugin
    is_doc_only = false,
}

function HackerNews:init()
    self.library = library.new{
        dir = DataStorage:getFullDataDir() .. "/hackernews",
        fs = lfs,
        delete_file = function(path) self:deleteDigest(path) end,
    }
    self.ui.menu:registerToMainMenu(self)
    self:registerReadeckSave()
end

function HackerNews:readeckConfigured()
    local base = (self:getSetting("readeck_base") or ""):match("^%s*(.-)%s*$") or ""
    return base ~= ""
end

function HackerNews:readeckApiSaveEnabled()
    local token = (self:getSetting("readeck_api_token") or ""):match("^%s*(.-)%s*$") or ""
    return self:readeckConfigured() and token ~= ""
end

function HackerNews:readeckEmbedEnabled()
    return self:readeckApiSaveEnabled() and self:getSetting("readeck_embed") ~= false
end

-- Same cancel rule as HN fetches (design D9): a tap on the progress message kills the request.
-- Returns code, headers, body, or nil, nil, nil, digest.CANCELLED.
function HackerNews:readeckHttp(trap_widget, method, url, body_str, headers)
    local completed, code, resp_headers, body, err = Trapper:dismissableRunInSubprocess(function()
        local request = { method = method, url = url, headers = headers or {} }
        if body_str then
            request.source = ltn12.source.string(body_str)
            if not request.headers["Content-Length"] then
                request.headers["Content-Length"] = tostring(#body_str)
            end
        end
        return http_request_body(request)
    end, trap_widget)
    if not completed then return nil, nil, nil, digest.CANCELLED end
    return code, resp_headers, body, err
end

function HackerNews:registerReadeckSave()
    if not self:readeckApiSaveEnabled() or not self.ui.link then return end
    if not self.ui.link.addToExternalLinkDialog then return end
    local base = (self:getSetting("readeck_base") or ""):match("^%s*(.-)%s*$")
    local token = (self:getSetting("readeck_api_token") or ""):match("^%s*(.-)%s*$")
    self.ui.link:addToExternalLinkDialog("hn_readeck", function(this, link_url)
        return {
            text = _("Add to readeck hacker-news"),
            show_in_dialog_func = function()
                return readeck.save_target_url(link_url, base) ~= nil
            end,
            callback = function()
                local article_url = readeck.save_target_url(link_url, base)
                if not article_url then return end
                UIManager:close(this.external_link_dialog)
                NetworkMgr:runWhenOnline(function()
                    Trapper:wrap(function()
                        local progress = InfoMessage:new{
                            text = _("Saving to Readeck…\n\nTap to cancel."),
                        }
                        UIManager:show(progress)
                        UIManager:forceRePaint()
                        local cancelled = false
                        local ok, err = readeck.save{
                            base = base,
                            token = token,
                            url = article_url,
                            labels = { config.readeck_tag },
                            http_request = function(request)
                                local completed, code, headers = Trapper:dismissableRunInSubprocess(function()
                                    return http_request(request)
                                end, progress)
                                if not completed then
                                    cancelled = true
                                    return nil, nil
                                end
                                return code, headers
                            end,
                        }
                        UIManager:close(progress)
                        if cancelled then
                            UIManager:show(InfoMessage:new{ text = _("Readeck: save cancelled."), timeout = 2 })
                        elseif ok then
                            UIManager:show(InfoMessage:new{
                                text = T(_("Saved to Readeck with label %1."), config.readeck_tag),
                                timeout = 2,
                            })
                        else
                            UIManager:show(InfoMessage:new{ text = T(_("Readeck: %1"), tostring(err)) })
                        end
                    end)
                end)
            end,
        }
    end)
end

function HackerNews:getSetting(key)
    local value = (G_reader_settings:readSetting("hackernews") or {})[key]
    if value == nil then return config.defaults[key] end
    return value
end

function HackerNews:saveSetting(key, value)
    local settings = G_reader_settings:readSetting("hackernews") or {}
    settings[key] = value
    G_reader_settings:saveSetting("hackernews", settings)
end

function HackerNews:feed()
    return find_feed(self:getSetting("feed")) or find_feed(config.defaults.feed)
end

function HackerNews:addToMainMenu(menu_items)
    menu_items.hacker_news = {
        text = _("Hacker News"),
        sorting_hint = "tools",
        sub_item_table = {
            {
                text_func = function() return T(_("Refresh: HN %1"), self:feed().name) end,
                callback = function() self:refresh() end,
            },
            {
                text = _("Open latest"),
                enabled_func = function() return self.library:latest(self:feed().name) ~= nil end,
                callback = function() self:open(self.library:latest(self:feed().name)) end,
            },
            {
                text = _("Settings"),
                sub_item_table = {
                    {
                        text_func = function() return T(_("Feed: %1"), self:feed().name) end,
                        sub_item_table = self:feedMenu(),
                    },
                    self:numberMenuItem("count", _("Stories per digest"), 1, 100),
                    self:numberMenuItem("keep", _("Digests to keep"), 1, 20),
                    self:urlMenuItem("readeck_base", _("Readeck instance URL"), "https://readeck.example.com"),
                    self:urlMenuItem("readeck_api_token", _("Readeck API token"), _("optional")),
                    {
                        text = _("Embed articles via Readeck"),
                        enabled_func = function() return self:readeckApiSaveEnabled() end,
                        checked_func = function() return self:getSetting("readeck_embed") end,
                        callback = function()
                            self:saveSetting("readeck_embed", not self:getSetting("readeck_embed"))
                        end,
                    },
                },
            },
        },
    }
end

function HackerNews:feedMenu()
    local items = {}
    for _, feed in ipairs(config.feeds) do
        items[#items + 1] = {
            text = feed.name,
            radio = true,
            checked_func = function() return self:feed() == feed end,
            callback = function() self:saveSetting("feed", feed.id) end,
        }
    end
    return items
end

function HackerNews:urlMenuItem(key, title, hint)
    local secret = key == "readeck_api_token"
    return {
        text_func = function()
            local value = self:getSetting(key)
            if value == "" or value == nil then
                return T("%1: (not set)", title)
            end
            if secret then
                return T("%1: %2", title, _("set"))
            end
            return T("%1: %2", title, value)
        end,
        keep_menu_open = true,
        callback = function(touchmenu_instance)
            local dialog
            local function close_without_saving()
                UIManager:close(dialog)
            end
            dialog = InputDialog:new{
                title = title,
                input = self:getSetting(key),
                input_hint = hint,
                text_type = secret and "password" or nil,
                -- Cancel has id "close": KOReader calls it for a tap outside the dialog
                -- once the keyboard is hidden. The onTap below also cancels a tap that
                -- misses both the dialog and the keyboard, same as SpinWidget.
                buttons = {
                    {
                        {
                            text = _("Cancel"),
                            id = "close",
                            callback = close_without_saving,
                        },
                        {
                            text = _("Save"),
                            is_enter_default = true,
                            callback = function()
                                local value = dialog:getInputText():match("^%s*(.-)%s*$") or ""
                                self:saveSetting(key, value)
                                UIManager:close(dialog)
                                if key == "readeck_base" or key == "readeck_api_token" then
                                    self:registerReadeckSave()
                                end
                                touchmenu_instance:updateItems()
                            end,
                        },
                    },
                    {
                        {
                            text = _("Clear"),
                            callback = function()
                                self:saveSetting(key, "")
                                UIManager:close(dialog)
                                if key == "readeck_base" or key == "readeck_api_token" then
                                    self:registerReadeckSave()
                                end
                                touchmenu_instance:updateItems()
                            end,
                        },
                    },
                },
            }
            function dialog:onTap(arg, ges)
                local outside_dialog = self.dialog_frame and self.dialog_frame.dimen
                    and ges.pos:notIntersectWith(self.dialog_frame.dimen)
                local keyboard = self._input_widget and self._input_widget.keyboard
                local outside_keyboard = not (keyboard and keyboard.dimen)
                    or ges.pos:notIntersectWith(keyboard.dimen)
                if outside_dialog and outside_keyboard then
                    self:onCloseDialog()
                    return true
                end
                return InputDialog.onTap(self, arg, ges)
            end
            UIManager:show(dialog)
            dialog:onShowKeyboard()
        end,
    }
end

function HackerNews:numberMenuItem(key, title, min, max)
    return {
        text_func = function() return T("%1: %2", title, self:getSetting(key)) end,
        keep_menu_open = true,
        callback = function(touchmenu_instance)
            UIManager:show(SpinWidget:new{
                title_text = title,
                value = self:getSetting(key),
                value_min = min,
                value_max = max,
                default_value = config.defaults[key],
                callback = function(spin)
                    self:saveSetting(key, spin.value)
                    touchmenu_instance:updateItems()
                end,
            })
        end,
    }
end

function HackerNews:open(path)
    filemanagerutil.openFile(self.ui, path, nil, true) -- true: don't ask, the user just did
end

-- Deletes a digest and what KOReader keeps about it, unless it's the open document:
-- that one is left for a later refresh to prune.
function HackerNews:deleteDigest(path)
    local open_file = self.ui.document and self.ui.document.file
    if open_file and ffiUtil.realpath(open_file) == ffiUtil.realpath(path) then return end
    FileManager:deleteFile(path, true)
end

function HackerNews:refresh()
    NetworkMgr:runWhenOnline(function()
        Trapper:wrap(function() self:buildDigest() end)
    end)
end

-- Builds a digest (design §2.2). Runs in a Trapper coroutine.
function HackerNews:buildDigest()
    local feed = self:feed()
    local progress -- the InfoMessage on screen; tapping it cancels the refresh
    local function show_progress(text)
        if progress then UIManager:close(progress) end
        progress = InfoMessage:new{ text = text }
        UIManager:show(progress)
        UIManager:forceRePaint()
    end

    show_progress(T(_("HN %1: loading the story list…\n\nTap to cancel."), feed.name))
    local fetched_at = os.time()
    local base = (self:getSetting("readeck_base") or ""):match("^%s*(.-)%s*$") or ""
    local token = (self:getSetting("readeck_api_token") or ""):match("^%s*(.-)%s*$") or ""
    local readeck_embed
    if self:readeckEmbedEnabled() then
        -- Cleanup deletes must finish even if the user already tapped cancel.
        local cancellable = true
        local client = readeck.client{
            base = base,
            token = token,
            json_decode = rapidjson.decode,
            http = function(method, url, body_str, headers)
                if not cancellable then
                    local request = { method = method, url = url, headers = headers or {} }
                    if body_str then
                        request.source = ltn12.source.string(body_str)
                        if not request.headers["Content-Length"] then
                            request.headers["Content-Length"] = tostring(#body_str)
                        end
                    end
                    return http_request_body(request)
                end
                -- `progress` is the banner currently on screen; show_progress replaces it.
                return self:readeckHttp(progress, method, url, body_str, headers)
            end,
        }
        readeck_embed = {
            client = client,
            temp_label = config.readeck_temp_tag,
            article_timeout_sec = config.readeck_article_timeout_sec,
            global_timeout_sec = config.readeck_refresh_timeout_sec,
            poll_interval_sec = config.readeck_poll_interval_sec,
            before_cleanup = function() cancellable = false end,
            wait = function(seconds)
                local completed = Trapper:dismissableRunInSubprocess(function()
                    socket.sleep(seconds)
                    return "ok"
                end, progress, true)
                if not completed then return digest.CANCELLED end
            end,
            progress_waiting = function(pending)
                show_progress(T(_("HN %1: waiting for Readeck (%2 left)…\n\nTap to cancel."),
                    feed.name, pending))
            end,
        }
    end
    local result, err = digest.build{
        source = source.new{
            fetch = function(url) return fetch_cancellable(url, progress) end,
            json_decode = rapidjson.decode,
        },
        library = self.library,
        new_zip_writer = function() return Archiver.Writer:new{} end,
        feed = feed,
        count = self:getSetting("count"),
        readeck_embed = readeck_embed,
        fetched_at = fetched_at,
        progress = function(i, n)
            show_progress(T(_("HN %1: story %2 of %3…\n\nTap to cancel."), feed.name, i, n))
        end,
    }
    UIManager:close(progress)

    if err == digest.CANCELLED then
        UIManager:show(InfoMessage:new{ text = T(_("HN %1: refresh cancelled."), feed.name), timeout = 2 })
        return
    elseif not result then
        logger.warn("HackerNews: refresh failed:", err)
        UIManager:show(InfoMessage:new{ text = T(_("HN %1: refresh failed.\n\n%2"), feed.name, tostring(err)) })
        return
    end

    self.library:prune(self:getSetting("keep"))
    if FileManager.instance then
        FileManager.instance:onRefresh() -- show the new list if the browser is on this folder
    end
    local ready = result.story_count == result.requested_count
        and T(N_("HN %1: %2 story ready.", "HN %1: %2 stories ready.", result.story_count),
            feed.name, result.story_count)
        or T(_("HN %1: %2 of %3 stories ready."), feed.name, result.story_count, result.requested_count)
    if result.article_count and result.article_count > 0 then
        ready = ready .. "\n" .. T(N_("Readeck: %1 article embedded.",
            "Readeck: %1 articles embedded.", result.article_count), result.article_count)
    elseif readeck_embed then
        ready = ready .. "\n" .. _("Readeck: no articles embedded (check URL, token, and Embed setting).")
    end
    UIManager:show(ConfirmBox:new{
        text = ready .. "\n" .. _("Open now?"),
        cancel_text = _("Later"),
        ok_text = _("Open"),
        ok_callback = function() self:open(result.path) end,
    })
end

return HackerNews
