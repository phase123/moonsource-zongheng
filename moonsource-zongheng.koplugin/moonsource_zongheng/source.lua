--[[--
纵横中文网数据源。

公开读取搜索、分类、详情、目录和免费章节；Cookie 登录后同步书架和章节级进度。
VIP 未购章节由 Chapter.vipFetcher 转为临时提示，已购密文走官网页面解码流程。

@module moonsource_zongheng.source
--]]

local Browse = require("source.browse")
local Chapter = require("source.chapter")
local Client = require("moonsource_zongheng.client")
local Mapper = require("moonsource_zongheng.mapper")
local ReviewCache = require("book.review_cache")
local ReviewLocate = require("book.review_locate")
local Reviews = require("moonsource_zongheng.reviews")
local Shelf = require("source.shelf")
local SourceBase = require("source.base")
local Text = require("utils.text")
local Toc = require("source.toc")
local _ = require("l10n").get("moonsource_zongheng")

local Zongheng = {}

local SOURCE_ID = "ext.zongheng"
local FETCH_INTERVAL = 1

---@return BookSourceMeta
function Zongheng.meta()
    return require("moonsource_zongheng._meta")
end

---@class ZonghengSource : SourceBase
local Source = setmetatable({ shelf_add = true }, { __index = SourceBase })
Source.__index = Source

---@return ZonghengSource
function Zongheng.new()
    local meta = Zongheng.meta()
    return setmetatable({
        id = meta.id,
        name = meta.name,
        type = meta.type,
    }, Source)
end

---@return boolean
function Source:configured()
    return Client.cookie() ~= nil
end

---@return SourceCapabilities
function Source:capabilities()
    return {
        scrape = false,
        edit = false,
        stats_pull = false,
        shelf_cache = false,
        shelf_push = true,
        shelf_add = true,
    }
end

--- 搜索：顺序翻页，最多返回 60 本。
function Source:searchAsync(keyword, cb)
    keyword = Text.trim(keyword or "")
    if keyword == "" then
        return SourceBase.defer(cb, { data = {} })
    end
    return Browse.pages(function(page, done)
        return Client.searchAsync(keyword, page, 20, function(books, meta)
            if not books then done(nil, meta); return end
            done(books, nil, meta and meta.has_more)
        end)
    end, 60, {}, cb)
end

--- 分类发现：分类和连载状态可组合切换。
function Source:browseAsync(opts, cb)
    opts = opts or {}
    local handle = { cancelled = false, active = nil }
    local function run(config)
        if handle.cancelled then return end
        local category, status, subcategory, word, vip, order = Mapper.parseNode(opts.node, config)
        local groups = Mapper.storeGroups(config, category, status, subcategory, word, vip, order)
        local pending = true
        local job = Browse.pages(function(page, done)
            return Client.storeSearchAsync({
                category = category,
                status = status,
                subcategory = subcategory,
                word = word,
                vip = vip,
                page = page,
                page_size = 20,
                order = order,
            }, function(books, meta)
                if not books then done(nil, meta); return end
                done(books, nil, meta and meta.has_more)
            end)
        end, opts.limit or 60, groups, function(result, err)
            if handle.cancelled then return end
            if result then result.groups = groups end
            cb(result, err)
        end)
        if pending then handle.active = job end
    end
    if self._store_config then
        run(self._store_config)
    else
        local pending = true
        local job = Client.storeConfAsync(function(config, err)
            pending = false
            if handle.cancelled then return end
            handle.active = nil
            if not config then cb(nil, err); return end
            self._store_config = config
            run(config)
        end)
        if pending then handle.active = job end
    end
    function handle.cancel()
        handle.cancelled = true
        if handle.active and handle.active.cancel then handle.active.cancel() end
    end
    return handle
end

--- 详情。
function Source:getDetailAsync(identity, cb)
    local cancelled = false
    local active
    active = Client.detailAsync(identity.stable_id, function(html, err)
        active = nil
        if cancelled then return end
        if not html then cb(nil, err); return end
        local book, map_err = Mapper.detail(html, identity.stable_id)
        if not book then cb(nil, map_err); return end
        local saved, save_err = require("book.store").rememberDetail(book)
        if not saved then cb(nil, save_err or _("书籍信息保存失败")); return end
        cb(saved)
    end)
    return { cancel = function()
        cancelled = true
        if active and active.cancel then active.cancel() end
    end }
end

local function fetch_toc(self, identity, cb)
    local cancelled = false
    local active
    active = Client.tocAsync(identity.stable_id, function(wire, err)
        active = nil
        if cancelled then return end
        if not wire then cb(nil, err); return end
        local toc, map_err = Mapper.toc(wire)
        if not toc then cb(nil, map_err); return end
        if #toc == 0 then cb(nil, _("纵横目录为空")); return end
        if not Toc.put(self.id, identity.stable_id, toc) then
            cb(nil, _("章节目录保存失败"))
            return
        end
        cb(toc)
    end)
    return { cancel = function()
        cancelled = true
        if active and active.cancel then active.cancel() end
    end }
end

--- 目录：优先读本地缓存，force 时强刷。
function Source:loadTocAsync(identity, cb, force)
    if not force then
        local cached = Toc.read(self.id, identity.stable_id)
        if cached and #cached > 0 then
            return SourceBase.defer(cb, cached)
        end
    end
    return fetch_toc(self, identity, cb)
end

Source.refreshTocAsync = fetch_toc

--- 书源打开的正文回调；VIP 章由公共 helper 转为临时提示。
local function vip_content_fetcher(source, open)
    return Chapter.vipFetcher(source, Client.contentAsync, open, ReviewLocate.prepareChapterEnd)
end

--- 打开整本 / 指定章节。
function Source:openBookAsync(identity, opts, cb)
    local open = opts and opts.chapter_idx and Chapter.openAsync or Chapter.openWithUi
    return open(self, identity, identity.book, opts, {
        loadToc = function(ref, done) return self:loadTocAsync(ref, done) end,
        fetchContent = vip_content_fetcher(self, true),
        reuse = ReviewLocate.reuseChapterEnd,
    }, cb)
end

--- 阅读中预取后续章节。
function Source:prefetchChaptersAsync(identity, toc, from_idx, count, cb)
    return Chapter.prefetchAsync(identity, identity.book, toc, from_idx, count, {
        fetchContent = vip_content_fetcher(self, false),
        interval_seconds = FETCH_INTERVAL,
        reuse = ReviewLocate.reuseChapterEnd,
    }, cb)
end

--- 整本缓存。
function Source:cacheAllChaptersAsync(identity, on_progress, cb, range)
    return Chapter.cacheAllAsync(self, identity, vip_content_fetcher(self, false),
        on_progress, cb, FETCH_INTERVAL, range, ReviewLocate.reuseChapterEnd)
end

--- 远端书架快照。
local Remote = {}

function Remote:shelfSyncAsync(cb)
    return Client.shelfAsync(Client.cookie(), cb)
end

function Remote:addToShelfAsync(stable_id, cb)
    return Client.addShelfAsync(stable_id, cb)
end

function Remote:removeFromShelfAsync(stable_id, cb)
    return Client.removeShelfAsync(stable_id, cb)
end

--- 书架双向同步。
function Source:syncBooksAsync(opts, cb)
    if not self:configured() then
        return SourceBase.skipped(cb, "zongheng not logged in")
    end
    return Shelf.syncAsync(self.id, Remote, Mapper.shelfList, opts, cb)
end

--- 进度同步在未登录时直接 skipped，避免把本地脏行误标为已同步。
function Source:syncProgressAsync(opts, cb)
    if not self:configured() then
        return SourceBase.skipped(cb, "zongheng not logged in")
    end
    return SourceBase.syncProgressAsync(self, opts, cb)
end

--- 拉取最近阅读中的章节位置；远端只提供到章，不提供章内正文位置。
function Source:getProgressAsync(identity, cb)
    if not self:configured() then
        return SourceBase.defer(cb, nil, nil, { empty = true })
    end
    local cancelled, active = false, nil
    active = Client.findFootprintAsync(identity.stable_id, function(row, err, meta)
        active = nil
        if cancelled then return end
        if not row then
            if meta and meta.empty then cb(nil, nil, { empty = true })
            else cb(nil, err) end
            return
        end
        active = self:loadTocAsync(identity, function(toc, toc_err)
            active = nil
            if cancelled then return end
            if not toc then cb(nil, toc_err); return end
            local idx = Toc.index(self.id, identity.stable_id, row.chapter_id)
            if not idx then cb(nil, nil, { empty = true }); return end
            cb({
                chapter_idx = idx,
                chapter_title = row.chapter_title or toc[idx].title,
                fraction = (idx - 1) / #toc,
                extra = {
                    chapter_uid = row.chapter_id,
                    chapter_idx = idx,
                },
            })
        end)
    end)
    return { cancel = function()
        cancelled = true
        if active and active.cancel then active.cancel() end
    end }
end

--- 章节级进度上报。
function Source:putProgressAsync(identity, pos, cb)
    if not self:configured() then
        return SourceBase.defer(cb, nil, _("未登录纵横中文网"))
    end
    local cancelled, active = false, nil
    local function send(chapter)
        if not chapter or not chapter.uid then
            cb(nil, _("缺少纵横章节位置"))
            return
        end
        active = Client.updateFootprintAsync(identity.stable_id, chapter.uid, function(ok, err)
            active = nil
            if cancelled then return end
            cb(ok and true or nil, err)
        end)
    end
    local idx = tonumber(pos.chapter_idx) or tonumber(identity.chapter_idx)
    if not idx and pos.extra and pos.extra.chapter_uid ~= nil then
        send({ uid = tostring(pos.extra.chapter_uid) })
        return { cancel = function()
            cancelled = true
            if active and active.cancel then active.cancel() end
        end }
    end
    local cached = Toc.read(self.id, identity.stable_id)
    if cached and idx and cached[idx] then
        send(cached[idx])
    else
        active = self:loadTocAsync(identity, function(toc, err)
            active = nil
            if cancelled then return end
            if not toc then cb(nil, err); return end
            if not idx then cb(nil, _("缺少纵横章节位置")); return end
            send(toc[idx])
        end)
    end
    return { cancel = function()
        cancelled = true
        if active and active.cancel then active.cancel() end
    end }
end

---@class ZonghengCancelState
---@field cancelled boolean
---@field active { cancel: fun()|nil }|nil
---@field cancel fun()

local function new_chain()
    ---@type ZonghengCancelState
    local state = { cancelled = false, active = nil, cancel = function() end }
    function state.cancel()
        state.cancelled = true
        if state.active and state.active.cancel then state.active.cancel() end
    end
    return state
end

local function chain_step(state, start, on_done)
    if state.cancelled then return end
    local pending = true
    local function done(...)
        pending = false
        state.active = nil
        if state.cancelled then return end
        local inner = on_done(...)
        if inner then
            if state.cancelled then
                if inner.cancel then inner.cancel() end
            else
                state.active = inner
            end
        end
    end
    local job = start(done)
    if pending and job then state.active = job end
end

local function with_chapter_uid(self, identity, cb)
    local state = new_chain()
    local idx = tonumber(identity.chapter_idx)
    if not idx then
        chain_step(state, function(done)
            return SourceBase.defer(done, nil, _("缺少纵横章节位置"))
        end, cb)
        return state
    end
    local cached = Toc.uid(self.id, identity.stable_id, idx)
    if cached then
        chain_step(state, function(done)
            return SourceBase.defer(done, cached)
        end, cb)
        return state
    end
    chain_step(state, function(done)
        return self:loadTocAsync(identity, done)
    end, function(toc, err)
        if not toc then cb(nil, err); return end
        local uid = Toc.uid(self.id, identity.stable_id, idx)
        if not uid then cb(nil, _("缺少纵横章节位置")); return end
        return cb(uid)
    end)
    return state
end

local function with_forum_id(self, book_id, cb)
    local state = new_chain()
    local cached = self._forum_ids and self._forum_ids[tostring(book_id)]
    if cached then
        chain_step(state, function(done)
            return SourceBase.defer(done, cached)
        end, cb)
        return state
    end
    chain_step(state, function(done)
        return Client.forumInfoAsync(book_id, done)
    end, function(id, err)
        if not id then cb(nil, err); return end
        self._forum_ids = self._forum_ids or {}
        self._forum_ids[tostring(book_id)] = tostring(id)
        return cb(tostring(id))
    end)
    return state
end

--- 阅读页是否显示本人段评（匿名公开接口）。
function Source:paragraphReviewsEnabled()
    return require("source.review_setting").enabled(self.id)
end

--- 本章有段评的段落哈希与数量。
function Source:paragraphHotspotsAsync(identity, cb)
    return ReviewCache.hotspotsAsync(identity, function(done)
        return with_chapter_uid(self, identity, function(uid, err)
            if not uid then done(nil, err); return end
            return Client.paragraphCodesAsync(identity.stable_id, uid, function(data, request_err)
                if not data then done(nil, request_err); return end
                done(Reviews.paragraphHotspots(data))
            end)
        end)
    end, cb)
end

--- 章末章节评论热点。
function Source:chapterReviewHotspotsAsync(identity, cb)
    return self:paragraphReviewPageAsync(identity, "-1", 0, function(page, err)
        if not page then cb(nil, err); return end
        if #page.items == 0 then cb({}); return end
        local total = page.total or #page.items
        cb({
            {
                range = "-1",
                text = _("本章讨论"),
                total = total,
                badge = total > 99 and "99+" or tostring(total),
                heading = _("章节评论"),
                anchor = ReviewLocate.CHAPTER_ANCHOR,
            },
        })
    end)
end

--- 段评/章评页；range="-1" 时取章节评论。
function Source:paragraphReviewPageAsync(identity, range, max_idx, cb)
    local chapter_comments = tostring(range) == "-1"
    local code = chapter_comments and nil or Reviews.codeOfRange(range)
    if not chapter_comments and not code then
        return SourceBase.defer(cb, nil, _("纵横段评位置无效"))
    end
    -- 同一 MD5 可能对应多个重复段落；缓存与热点都以基础 MD5 为键。
    local cache_range = chapter_comments and range or code
    return ReviewCache.pageAsync(identity, cache_range, max_idx, function(done)
        return with_chapter_uid(self, identity, function(uid, err)
            if not uid then done(nil, err); return end
            return with_forum_id(self, identity.stable_id, function(forum_id, forum_err)
                if not forum_id then done(nil, forum_err); return end
                if chapter_comments then
                    return Client.chapterCommentsAsync(identity.stable_id, uid, forum_id,
                        function(data, request_err)
                            if not data then done(nil, request_err); return end
                            done(Reviews.page(data, 0, true))
                        end)
                end
                return Client.paragraphCommentsAsync(identity.stable_id, uid, forum_id, code, "",
                    max_idx, function(data, request_err)
                        if not data then done(nil, request_err); return end
                        done(Reviews.page(data, max_idx, false))
                    end)
            end)
        end)
    end, cb)
end

--- 把段落哈希热点定位到当前章节 HTML。
function Source:locateHotspots(hotspots, html)
    return Reviews.locate(hotspots, html)
end

Zongheng.SOURCE_ID = SOURCE_ID

return Zongheng
