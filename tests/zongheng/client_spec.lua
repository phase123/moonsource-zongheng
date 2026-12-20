--[[--
纵横中文网 HTTP 客户端离线用例。

@module tests.zongheng.client_spec
--]]
---@diagnostic disable: undefined-field, missing-fields, inject-field

local Assert = require("support.assert")
local JSONStub = require("support.json_stub")

local creds = {}
package.preload["utils.settings"] = function()
    return {
        getSource = function() return creds end,
        get = function() return {} end,
        save = function() end,
    }
end
package.preload["http.timeout"] = function()
    return { net = function() return 1 end }
end
package.preload["json"] = function()
    return { decode = JSONStub.decode, encode = JSONStub.encode }
end

local expired_messages = {}
local ok_calls = 0
package.preload["source.auth"] = function()
    return {
        expire = function(_id, msg)
            expired_messages[#expired_messages + 1] = msg
            return msg
        end,
        ok = function() ok_calls = ok_calls + 1 end,
    }
end

local decrypt_result = "<p>解密正文</p>"
package.preload["moonsource_zongheng.decrypt"] = function()
    return {
        decode = function()
            if type(decrypt_result) == "string" then return decrypt_result end
            return nil, decrypt_result.err
        end,
    }
end

local requests, replies, deferred_reply
package.preload["http.request"] = function()
    return {
        get = function(url, opts, cb)
            requests[#requests + 1] = { method = "GET", url = url, opts = opts }
            local reply = table.remove(replies, 1) or {}
            if reply.defer then deferred_reply = function() cb(reply.body, reply.err, reply.res) end
            else cb(reply.body, reply.err, reply.res) end
            return { cancel = function() reply.cancelled = true end }
        end,
        post = function(url, body, opts, cb)
            requests[#requests + 1] = { method = "POST", url = url, body = body, opts = opts }
            local reply = table.remove(replies, 1) or {}
            if reply.defer then deferred_reply = function() cb(reply.body, reply.err, reply.res) end
            else cb(reply.body, reply.err, reply.res) end
            return { cancel = function() reply.cancelled = true end }
        end,
        headerAll = function(res, key)
            if not res or not res.headers then return {} end
            local value = res.headers[key] or res.headers[key:lower()]
            return type(value) == "table" and value or (value and { value } or {})
        end,
    }
end

for _idx, name in ipairs({
    "moonsource_zongheng.client",
    "moonsource_zongheng.mapper",
    "moonsource_zongheng.reviews",
    "source.base",
    "source.cookie_login",
}) do
    package.loaded[name] = nil
end

local Client = require("moonsource_zongheng.client")
local Text = require("utils.text")

local function reset()
    requests, replies, deferred_reply = {}, {}, nil
    creds = {}
    expired_messages = {}
    ok_calls = 0
    decrypt_result = "<p>解密正文</p>"
end

local function json(value)
    return JSONStub.encode(value)
end

local function has(value, needle)
    return type(value) == "string" and value:find(needle, 1, true) ~= nil
end

do
    reset()
    Assert.eq(Client.csrf("foo=1; __zhct=token%2Babc"), "token%2Babc", "__zhct 不是 URL 参数")
    Assert.is_nil(Client.csrf("__zhct="))
    local account = Client.accountFromWire({
        result = { userId = 42 },
        data = { nickName = "合成读者", user = { avatar = "a" } },
    })
    Assert.eq(account.id, "42")
    Assert.eq(account.nickname, "合成读者")
end

do
    reset()
    replies = {
        {
            body = json({ status = 1, data = { userId = 42, nickName = "测试读者" } }),
            res = { code = 200, headers = { ["Set-Cookie"] = { "logon=abc; Path=/" } } },
        },
        {
            body = "home",
            res = { code = 200, headers = { ["Set-Cookie"] = { "__zhct=token123; Path=/" } } },
        },
    }
    local ok, account, err = false, nil, nil
    Client.loginCheckAsync("logon=abc", function(result, reason, acc)
        ok, err, account = result, reason, acc
    end)
    Assert.is_true(ok)
    Assert.is_nil(err)
    Assert.eq(account.id, "42")
    Assert.eq(account.nickname, "测试读者")
    Assert.is_true(has(account.cookie, "__zhct=token123"))
    Assert.is_true(has(requests[1].url, "/api/user/userinfo?fat=1"))
end

do
    reset()
    local logon = Text.base64Encode("42|session")
    replies = {
        {
            body = json({ status = 1, data = { nickName = "真实返回", vipLevel = 0 } }),
            res = { code = 200, headers = {} },
        },
    }
    local ok, account
    Client.loginCheckAsync("logon=" .. logon .. "; __zhct=token123", function(result, _err, acc)
        ok, account = result, acc
    end)
    Assert.is_true(ok)
    Assert.eq(account.id, "42", "userinfo 未返回 userId 时从 logon Cookie 取稳定账号标识")
    Assert.eq(account.nickname, "真实返回")
end

do
    reset()
    replies = {
        {
            body = json({ status = 1, data = { userId = 42, nickName = "测试读者" } }),
            res = { code = 200, headers = { ["Set-Cookie"] = { "logon=abc; Path=/" } } },
        },
        {
            body = "home",
            res = { code = 200, headers = {} },
        },
    }
    local ok, err
    Client.loginCheckAsync("logon=abc", function(result, reason)
        ok, err = result, reason
    end)
    Assert.is_nil(ok)
    Assert.is_true(has(err, "__zhct"), "回退首页后仍缺 __zhct 时不能误报登录成功")
    Assert.eq(#expired_messages, 0)
end

do
    reset()
    creds.cookie = "logon=abc; __zhct=token123"
    replies = {
        {
            body = json({ code = 0, data = { datas = {
                total = 1, pageNo = 1, pageSize = 20,
                list = { {
                    bookId = 7, name = "测试书", authorName = "作者",
                    catePName = "玄幻奇幻", serialStatus = 0, totalWord = 100,
                } },
            } } }),
            res = { code = 200, headers = {} },
        },
    }
    local books, meta, err
    Client.searchAsync("测试书", 1, 20, function(list, page, reason)
        books, meta, err = list, page, reason
    end)
    Assert.is_nil(err)
    Assert.eq(books[1].title, "测试书")
    Assert.eq(meta.total, 1)
    Assert.is_true(has(requests[1].url, "search.zongheng.com/search/book"))
    Assert.is_true(has(requests[1].url, "keyword=%E6%B5%8B%E8%AF%95%E4%B9%A6"))
end

do
    reset()
    replies = {
        {
            body = json({
                code = 200,
                result = { pageNum = 2, pageSize = 5, pageCount = 1, bookList = {} },
            }),
            res = { code = 200, headers = {} },
        },
    }
    local books, page, err
    Client.storeSearchAsync({
        category = "8101",
        status = "0",
        subcategory = "8415",
        word = "1",
        vip = "0",
        order = "monthClick",
        page = 2,
        page_size = 5,
    }, function(list, meta, reason)
        books, page, err = list, meta, reason
    end)
    Assert.is_nil(err)
    Assert.eq(#books, 0)
    Assert.eq(page.page_no, 2)
    Assert.is_true(has(requests[1].body, "worksTypes=8101"))
    Assert.is_true(has(requests[1].body, "subWorksTypes=8415"))
    Assert.is_true(has(requests[1].body, "categoryId=8415"))
    Assert.is_true(has(requests[1].body, "totalWord=1"))
    Assert.is_true(has(requests[1].body, "serialStatus=0"))
    Assert.is_true(has(requests[1].body, "vip=0"))
    Assert.is_true(has(requests[1].body, "order=monthClick"))
    Assert.is_true(has(requests[1].body, "pageNum=2"))
end

do
    reset()
    creds.cookie = "logon=abc; __zhct=token123"
    replies = {
        { body = json({ code = 0, result = { chapterList = {} } }), res = { code = 200, headers = {} } },
    }
    Client.tocAsync("7", function() end)
    Assert.is_true(has(requests[1].opts.headers.Cookie, "logon=abc"),
        "目录请求携带登录 Cookie，服务端才能返回已购标记")
end

do
    reset()
    creds.cookie = "logon=abc; __zhct=token%2B123"
    replies = {
        {
            body = json({ code = 0, data = { bookShelf = {
                data = { { bookId = 1, bookName = "一" } },
                total = 2,
            } } }),
            res = { code = 200, headers = {} },
        },
        {
            body = json({ code = 0, data = { bookShelf = {
                data = { { bookId = 2, bookName = "二" } },
                total = 2,
            } } }),
            res = { code = 200, headers = {} },
        },
    }
    local rows, err
    Client.shelfAsync(creds.cookie, function(list, reason) rows, err = list, reason end)
    Assert.is_nil(err)
    Assert.len(rows, 2)
    Assert.eq(rows[2].bookId, 2)
    Assert.is_true(has(requests[1].url, "homeapi.zongheng.com/api/bookshelf"))
    Assert.is_true(has(requests[1].body, "__zhct=token%252B123"))
    Assert.is_true(has(requests[2].body, "pageNum=2"))
end

do
    reset()
    creds.cookie = "logon=abc; __zhct=token123"
    replies = {
        { body = json({ code = 42, message = "添加成功" }), res = { code = 200, headers = {} } },
        { body = json({ code = 0 }), res = { code = 200, headers = {} } },
    }
    local added, removed
    Client.addShelfAsync("7", function(ok) added = ok end)
    Client.removeShelfAsync("8", function(ok) removed = ok end)
    Assert.is_true(added)
    Assert.is_true(removed)
    Assert.is_true(has(requests[1].url, "homeapi.zongheng.com/api/user/addbookshelf"))
    Assert.eq(requests[1].opts.headers.Host, "wwwapi.zongheng.com")
    Assert.is_true(has(requests[1].body, "bookId=7"))
    Assert.is_true(has(requests[2].url, "homeapi.zongheng.com/api/delFavoritesBook"))
    Assert.is_true(has(requests[2].body, "idsStr=8"))
    Assert.is_true(has(requests[2].body, "__zhct=token123"))
end

do
    reset()
    replies = {
        { body = json({ code = 0, result = { id = 575357 } }), res = { code = 200, headers = {} } },
        { body = json({ status = 200, data = {
            { refParagraphCode = "02bcfc51", count = 3 },
        } }), res = { code = 200, headers = {} } },
        { body = json({ status = 1, data = { chapterPost = { { threadId = 9, content = "章评" } }, lastThreadId = 0 } }),
            res = { code = 200, headers = {} } },
        { body = json({ status = 1, data = { chapterPost = { { threadId = 10, content = "段评" } }, lastThreadId = 0 } }),
            res = { code = 200, headers = {} } },
    }
    local forum, codes, chapter, paragraph
    Client.forumInfoAsync("1380095", function(id) forum = id end)
    Client.paragraphCodesAsync("1380095", "89369436", function(data) codes = data end)
    Client.chapterCommentsAsync("1380095", "89369436", forum, function(data) chapter = data end)
    Client.paragraphCommentsAsync("1380095", "89369436", forum, "02bcfc51", "", 0, function(data) paragraph = data end)
    Assert.eq(forum, "575357")
    Assert.eq(codes[1].count, 3)
    Assert.eq(chapter.chapterPost[1].content, "章评")
    Assert.eq(paragraph.chapterPost[1].content, "段评")
    Assert.is_true(has(requests[2].url, "forum.zongheng.com/api/forums/paragraphCodes"))
    Assert.is_true(has(requests[3].url, "commentsType=0"))
    Assert.is_true(has(requests[4].url, "commentsType=2"))
end

do
    reset()
    local free_html = [[
        <body scriptsign="chapter" data-bookid="1" data-chapterid="2" data-vip="0" data-ec="0">
        <div class="title_txtbox">第一章</div>
        <div class="content"><p>第一段</p><p>第二段</p></div>
        </body>
    ]]
    replies = {
        { body = free_html, res = { code = 200, headers = {} } },
        { body = [[
            <body scriptsign="chapter" data-bookid="1" data-chapterid="3" data-vip="1" data-ec="0">
            <div class="title_txtbox">第二章</div>
            <div class="bookinfo"><span>本章字数：<i>3000</i></span></div>
            <div class="content"><p>预览</p></div>
            <div class="reader-end reader-order"><div>请先登录再阅读</div></div>
            </body>
        ]], res = { code = 200, headers = {} } },
        { body = [[
            <body scriptsign="chapter" data-bookid="1" data-chapterid="4" data-vip="1" data-ec="1">
            <div class="title_txtbox">第三章</div>
            <div id="ejccontent">Q0lQ|RU5D|S0VZ</div>
            </body>
        ]], res = { code = 200, headers = {} } },
    }
    local free, vip, vip_kind, decrypted
    Client.contentAsync("1", "2", function(text) free = text end)
    Client.contentAsync("1", "3", function(text, err, kind) vip, vip_kind = err or text, kind end)
    Client.contentAsync("1", "4", function(text) decrypted = text end)
    Assert.eq(free, "第一段\n第二段")
    Assert.eq(vip_kind, "unpaid")
    Assert.is_true(has(vip, "未购买"))
    Assert.eq(decrypted, "解密正文")
end

do
    reset()
    replies = {
        { defer = true, body = "<body scriptsign=\"chapter\"></body>", res = { code = 200, headers = {} } },
    }
    local called = false
    local handle = Client.contentAsync("1", "2", function() called = true end)
    handle.cancel()
    deferred_reply()
    Assert.is_false(called)
end

do
    reset()
    creds.cookie = "logon=abc; __zhct=token123"
    replies = {
        {
            body = json({ code = 0, data = { myBookReaded = {
                data = { { bookId = 7, chapterId = 88, chapterName = "第八章" } },
                total = 1,
            } } }),
            res = { code = 200, headers = {} },
        },
        { body = "{}", res = { code = 200, headers = {} } },
    }
    local row, err
    Client.findFootprintAsync("7", function(value, reason) row, err = value, reason end)
    Assert.is_nil(err)
    Assert.eq(row.chapter_id, "88")
    local updated = false
    Client.updateFootprintAsync("7", "88", function(ok) updated = ok end)
    Assert.is_true(updated)
    Assert.is_true(has(requests[1].url, "homeapi.zongheng.com/api/readfootprint"))
    Assert.is_true(has(requests[2].url, "read.zongheng.com/wwwapi/footprint/trace"))
    Assert.is_true(has(requests[2].body, "chapterId=88"))
end

do
    reset()
    creds.cookie = "logon=abc; __zhct=token123"
    replies = {
        { body = json({ code = -1, msg = "请先登录" }), res = { code = 200, headers = {} } },
    }
    local row, err
    Client.findFootprintAsync("7", function(value, reason) row, err = value, reason end)
    Assert.is_nil(row)
    Assert.eq(err, "纵横中文网登录已失效，请重新登录")
    Assert.eq(#expired_messages, 1, "-1 也要清理失效登录态")
end

