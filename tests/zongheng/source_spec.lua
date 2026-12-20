--[[--
纵横书源实例与 Moon 公共接口的集成用例。

@module tests.zongheng.source_spec
--]]
---@diagnostic disable: undefined-field, missing-fields, inject-field

local Assert = require("support.assert")
local Stubs = require("support.stubs")

local cfg = { show_paragraph_reviews = true }
package.preload["utils.settings"] = function()
    return {
        getSource = function() return cfg end,
        get = function() return {} end,
        save = function() end,
        saveSource = function() end,
    }
end
package.preload["source.review_setting"] = function()
    return { enabled = function() return cfg.show_paragraph_reviews == true end }
end

local saved_detail
package.preload["book.store"] = function()
    return {
        rememberDetail = function(book)
            saved_detail = book
            return book
        end,
    }
end

local toc_cache = {
    ["ext.zongheng\0book-1"] = {
        { idx = 1, uid = "101", title = "第一章", words = 100, vip = false },
        { idx = 2, uid = "102", title = "第二章", words = 200, vip = true },
    },
}
package.preload["source.toc"] = function()
    local Toc = {}
    local function key(source_id, stable_id) return tostring(source_id) .. "\0" .. tostring(stable_id) end
    function Toc.read(source_id, stable_id) return toc_cache[key(source_id, stable_id)] end
    function Toc.put(source_id, stable_id, list)
        toc_cache[key(source_id, stable_id)] = list
        return true
    end
    function Toc.uid(source_id, stable_id, idx)
        local list = Toc.read(source_id, stable_id)
        return list and list[tonumber(idx)] and list[tonumber(idx)].uid or nil
    end
    function Toc.index(source_id, stable_id, uid)
        local list = Toc.read(source_id, stable_id) or {}
        for _idx, chapter in ipairs(list) do
            if tostring(chapter.uid) == tostring(uid) then return chapter.idx end
        end
        return nil
    end
    return Toc
end

local shelf_calls
package.preload["source.shelf"] = function()
    return {
        syncAsync = function(source_id, remote, map, opts, cb)
            shelf_calls = { source_id = source_id, remote = remote, map = map, opts = opts }
            cb({ pulled = 1, pushed = 0, hidden = 0, conflicts = 0, skipped = false })
            return { cancel = function() end }
        end,
    }
end

package.preload["source.chapter"] = function()
    local vip_fetcher_args, open_ops
    return {
        openAsync = function(_source, _identity, _book, _opts, ops)
            open_ops = ops
            return { cancel = function() end }
        end,
        openWithUi = function() return { cancel = function() end } end,
        prefetchAsync = function() return { cancel = function() end } end,
        cacheAllAsync = function() return { cancel = function() end } end,
        vipFetcher = function(source, content, open, prepare)
            vip_fetcher_args = { source = source, content = content, open = open, prepare = prepare }
            return function() end
        end,
        lastArgs = function() return vip_fetcher_args end,
        lastOpenOps = function() return open_ops end,
    }
end

local hotspot_blob, page_blob, footprint_blob
local browse_opts
local cache_hotspots_calls = 0
local cache_page_calls = 0
local cache_page_ranges = {}
package.preload["book.review_cache"] = function()
    return {
        hotspotsAsync = function(_identity, fetch, cb)
            cache_hotspots_calls = cache_hotspots_calls + 1
            return fetch(function(value, err) cb(value, err) end)
        end,
        pageAsync = function(_identity, range, _max_idx, fetch, cb)
            cache_page_calls = cache_page_calls + 1
            cache_page_ranges[#cache_page_ranges + 1] = range
            return fetch(function(value, err) cb(value, err) end)
        end,
    }
end

local client_cookie
local client = {
    cookie = function() return client_cookie end,
    searchAsync = function(_keyword, _page, _size, cb)
        cb({
            {
                source_id = "ext.zongheng", stable_id = "book-1", title = "测试书名",
                authors = "作者", meta = {},
            },
        }, { has_more = false })
        return { cancel = function() end }
    end,
    storeConfAsync = function(cb)
        cb({
            categories = {
                { id = "0", title = "全部", children = {} },
                { id = "8101", title = "玄幻奇幻", children = {
                    { id = "8415", title = "东方玄幻" },
                } },
            },
            statuses = { { id = "9", title = "全部" }, { id = "0", title = "连载中" } },
            words = { { id = "0", title = "全部" }, { id = "1", title = "300万字以上" } },
            vips = { { id = "9", title = "全部" }, { id = "0", title = "免费" } },
            sorts = {
                { id = "weekOrder", title = "热度最高" },
                { id = "monthClick", title = "月点击" },
            },
        })
        return { cancel = function() end }
    end,
    storeSearchAsync = function(opts, cb)
        browse_opts = opts
        cb({
            { source_id = "ext.zongheng", stable_id = "book-2", title = "分类书", authors = "作者" },
        }, { has_more = false })
        return { cancel = function() end }
    end,
    detailAsync = function(_book_id, cb)
        cb([[<meta name="og:novel:book_name" content="详情书"><meta name="og:novel:author" content="作者">]])
        return { cancel = function() end }
    end,
    tocAsync = function(_book_id, cb)
        cb({
            code = 0,
            result = {
                chapterList = {
                    { tome = { tomeName = "正文" }, chapterViewList = {
                        { chapterId = 101, chapterName = "第一章", wordNums = 100, level = 0 },
                        { chapterId = 102, chapterName = "第二章", wordNums = 200, level = 1 },
                    } },
                },
            },
        })
        return { cancel = function() end }
    end,
    contentAsync = function(_book_id, _chapter_id, cb)
        cb("正文")
        return { cancel = function() end }
    end,
    shelfAsync = function(_cookie, cb)
        cb({ { bookId = 77, bookName = "书架书" } })
        return { cancel = function() end }
    end,
    addShelfAsync = function(book_id, cb)
        cb(book_id == "77" and true or nil)
        return { cancel = function() end }
    end,
    removeShelfAsync = function(book_id, cb)
        cb(book_id == "77" and true or nil)
        return { cancel = function() end }
    end,
    findFootprintAsync = function(_book_id, cb)
        cb(footprint_blob)
        return { cancel = function() end }
    end,
    updateFootprintAsync = function(book_id, chapter_id, cb)
        Assert.eq(book_id, "book-1")
        Assert.eq(chapter_id, "102")
        cb(true)
        return { cancel = function() end }
    end,
    paragraphCodesAsync = function(_book_id, chapter_id, cb)
        Assert.eq(chapter_id, "101")
        cb(hotspot_blob)
        return { cancel = function() end }
    end,
    paragraphCommentsAsync = function(_book_id, _chapter_id, forum_id, code, content, cursor, cb)
        Assert.eq(forum_id, "575357")
        Assert.eq(code, "2cbf81e52f37462fbd4e2982a9aec452")
        Assert.eq(content, "")
        Assert.eq(cursor, 0)
        cb(page_blob)
        return { cancel = function() end }
    end,
    chapterCommentsAsync = function(_book_id, chapter_id, forum_id, cb)
        Assert.eq(chapter_id, "101")
        Assert.eq(forum_id, "575357")
        cb({
            chapterPost = {
                { threadId = 90, nickName = "读者", content = "章节评论", createTime = 1791604283000 },
            },
            lastThreadId = 0,
        })
        return { cancel = function() end }
    end,
    forumInfoAsync = function(book_id, cb)
        Assert.eq(book_id, "book-1")
        cb("575357")
        return { cancel = function() end }
    end,
}
package.preload["moonsource_zongheng.client"] = function() return client end

for _idx, name in ipairs({
    "moonsource_zongheng.source",
    "moonsource_zongheng.mapper",
    "moonsource_zongheng.reviews",
    "source.base",
}) do
    package.loaded[name] = nil
end

local SourceModule = require("moonsource_zongheng.source")
local RegistrySource = SourceModule
local ChapterStub = require("source.chapter")
local ReviewLocate = require("book.review_locate")

do
    local meta = RegistrySource.meta()
    Assert.eq(meta.id, "ext.zongheng")
    Assert.eq(meta.name, "纵横中文网")
    Assert.eq(meta.type, "chapter")
    local source = RegistrySource.new()
    Assert.eq(source.id, "ext.zongheng")
    client_cookie = nil
    Assert.is_false(source:configured())
    client_cookie = "logon=x"
    Assert.is_true(source:configured())
    local caps = source:capabilities()
    Assert.is_true(caps.shelf_push)
    Assert.is_true(caps.shelf_add)
    Assert.is_false(caps.stats_pull)
    Assert.is_true(source:paragraphReviewsEnabled())
end

do
    local source = RegistrySource.new()
    source:openBookAsync({
        source_id = "ext.zongheng",
        stable_id = "book-1",
        chapter_idx = 1,
        book = { source_id = "ext.zongheng", stable_id = "book-1", title = "测试" },
    }, { chapter_idx = 1 }, function() end)
    local args = ChapterStub.lastArgs()
    Assert.not_nil(args)
    Assert.eq(args.prepare, ReviewLocate.prepareChapterEnd, "新章节要预留章末评论区锚点")
    Assert.eq(ChapterStub.lastOpenOps().reuse, ReviewLocate.reuseChapterEnd,
        "旧章节缓存打开时要补章末评论区锚点")
end

do
    local source = RegistrySource.new()
    local result
    source:searchAsync("测试", function(res, err) result = res; Assert.is_nil(err) end)
    Assert.eq(result.data[1].title, "测试书名")
end

do
    local source = RegistrySource.new()
    local result, err
    source:browseAsync({ node = "8101:0:8415:1:0:monthClick" },
        function(res, reason) result, err = res, reason end)
    Stubs.flush()
    Assert.is_nil(err)
    Assert.eq(result.data[1].title, "分类书")
    Assert.eq(result.groups[1].active, "8101:0:8415:1:0:monthClick")
    Assert.eq(#result.groups, 6)
    Assert.eq(browse_opts.category, "8101")
    Assert.eq(browse_opts.status, "0")
    Assert.eq(browse_opts.subcategory, "8415")
    Assert.eq(browse_opts.word, "1")
    Assert.eq(browse_opts.vip, "0")
    Assert.eq(browse_opts.order, "monthClick")
end

do
    local source = RegistrySource.new()
    local result, err
    source:browseAsync({ node = "8101:0" }, function(res, reason) result, err = res, reason end)
    Stubs.flush()
    Assert.is_nil(err)
    Assert.eq(result.groups[1].active, "8101:0:0:0:9:weekOrder",
        "旧两段节点继续按分类+状态解析")
    Assert.eq(browse_opts.subcategory, "0")
    Assert.eq(browse_opts.word, "0")
    Assert.eq(browse_opts.vip, "9")
    Assert.eq(browse_opts.order, "weekOrder")
end

do
    client_cookie = "logon=x"
    local source = RegistrySource.new()
    local book
    source:getDetailAsync({ stable_id = "book-1" }, function(value) book = value end)
    Assert.eq(book.title, "详情书")
    Assert.eq(saved_detail.stable_id, "book-1")
end

do
    local source = RegistrySource.new()
    local toc
    source:loadTocAsync({ stable_id = "book-1" }, function(value) toc = value end)
    Stubs.flush()
    Assert.len(toc, 2)
    Assert.eq(toc[2].uid, "102")
end

do
    client_cookie = "logon=x"
    local source = RegistrySource.new()
    local result
    source:syncBooksAsync({}, function(value) result = value end)
    Assert.eq(result.pulled, 1)
    Assert.eq(shelf_calls.source_id, "ext.zongheng")
    local rows
    shelf_calls.remote:shelfSyncAsync(function(value) rows = value end)
    Assert.eq(rows[1].bookId, 77)
    local added
    shelf_calls.remote:addToShelfAsync("77", function(ok) added = ok end)
    Assert.is_true(added)
    local removed
    shelf_calls.remote:removeFromShelfAsync("77", function(ok) removed = ok end)
    Assert.is_true(removed)
end

do
    client_cookie = "logon=x"
    footprint_blob = { book_id = "book-1", chapter_id = "102", chapter_title = "第二章" }
    local source = RegistrySource.new()
    local pos
    source:getProgressAsync({ source_id = "ext.zongheng", stable_id = "book-1", chapter_idx = 1 },
        function(value) pos = value end)
    Stubs.flush()
    Assert.eq(pos.chapter_idx, 2)
    Assert.eq(pos.extra.chapter_uid, "102")
    local ok
    source:putProgressAsync({ source_id = "ext.zongheng", stable_id = "book-1", chapter_idx = 2 },
        { chapter_idx = 2 }, function(value) ok = value end)
    Assert.is_true(ok)
end

do
    client_cookie = nil
    local source = RegistrySource.new()
    local result
    source:syncProgressAsync({}, function(value) result = value end)
    Stubs.flush()
    Assert.is_true(result.skipped)
end

do
    client_cookie = "logon=x"
    hotspot_blob = {
        { refParagraphCode = "2cbf81e52f37462fbd4e2982a9aec452", count = 7 },
    }
    page_blob = {
        chapterPost = { { threadId = 55, nickName = "读者", content = "段评内容" } },
        lastThreadId = 0,
    }
    local source = RegistrySource.new()
    local identity = {
        source_id = "ext.zongheng", stable_id = "book-1", chapter_idx = 1,
        source = source, book = { source_id = "ext.zongheng", stable_id = "book-1", title = "测试" },
    }
    local hotspots
    source:paragraphHotspotsAsync(identity, function(list, err)
        Assert.is_nil(err)
        hotspots = list
    end)
    Stubs.flush()
    Assert.eq(hotspots[1].range, "2cbf81e52f37462fbd4e2982a9aec452")
    Assert.eq(hotspots[1].total, 7)

    local page
    source:paragraphReviewPageAsync(identity, hotspots[1].range .. "#6", 0, function(value, err)
        Assert.is_nil(err)
        page = value
    end)
    Stubs.flush()
    Assert.eq(page.items[1].content, "段评内容")
    Assert.eq(cache_page_ranges[#cache_page_ranges], "2cbf81e52f37462fbd4e2982a9aec452")

    local chapter
    source:chapterReviewHotspotsAsync(identity, function(list, err)
        Assert.is_nil(err)
        chapter = list
    end)
    Stubs.flush()
    Assert.eq(chapter[1].range, "-1")
    Assert.eq(chapter[1].total, 1)
    Assert.eq(chapter[1].heading, "章节评论")
    Assert.is_true(cache_hotspots_calls >= 1)
    Assert.is_true(cache_page_calls >= 2)
end

