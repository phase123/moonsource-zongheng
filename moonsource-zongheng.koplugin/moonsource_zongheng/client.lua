--[[--
纵横中文网 HTTP 客户端（仅异步）。

公开页：搜索、分类书库、详情、目录、免费章节。
登录后：账号校验、书架双向同步、阅读足迹（章节级）与本人已购 VIP 正文。

@module moonsource_zongheng.client
--]]

local Auth = require("source.auth")
local CookieLogin = require("source.cookie_login")
local Decrypt = require("moonsource_zongheng.decrypt")
local JSON = require("utils.json")
local logger = require("utils.log")
local Mapper = require("moonsource_zongheng.mapper")
local Request = require("http.request")
local SourceBase = require("source.base")
local Text = require("utils.text")
local _ = require("l10n").get("moonsource_zongheng")
local T = require("ffi/util").template

local Client = {}

local SOURCE_ID = "ext.zongheng"
local BASE_WWW = "https://www.zongheng.com"
local BASE_SEARCH = "https://search.zongheng.com"
local BASE_BOOKAPI = "https://bookapi.zongheng.com"
local BASE_HOMEAPI = "https://homeapi.zongheng.com"
local BASE_HOME = "https://home.zongheng.com"
local BASE_READ = "https://read.zongheng.com"
local BASE_FORUM = "https://forum.zongheng.com"
local UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
    .. "(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
local TIMEOUT = require("http.timeout").net(1)
local MAX_SHELF_PAGES = 100
local MAX_FOOTPRINT_PAGES = 10

local function defer(cb, ...)
    return SourceBase.defer(cb, ...)
end

---@return string|nil
function Client.cookie()
    local cookie = require("utils.settings").getSource(SOURCE_ID).cookie
    return type(cookie) == "string" and cookie ~= "" and cookie or nil
end

--- Cookie 里的 __zhct；个人中心接口要求在表单里重复提交。
---@param cookie string|nil
---@return string|nil
function Client.csrf(cookie)
    if type(cookie) ~= "string" or cookie == "" then return nil end
    local token = cookie:match("^__zhct=([^;]+)") or cookie:match(";%s*__zhct=([^;]+)")
    -- Cookie 值不是 URL 参数；原样保留，交给 formEncode 做表单编码。
    return token and token ~= "" and token or nil
end

local function has_csrf(cookie)
    return Client.csrf(cookie) ~= nil
end

local function headers(cookie, referer, origin)
    local out = {
        ["User-Agent"] = UA,
        ["Accept"] = "application/json,text/html;q=0.9,*/*;q=0.8",
    }
    if type(cookie) == "string" and cookie ~= "" then out.Cookie = cookie end
    if referer then out.Referer = referer end
    if origin then out.Origin = origin end
    return out
end

local function login_gone()
    return _("纵横中文网登录已失效，请重新登录")
end

local function expired(cookie, msg)
    if cookie and cookie ~= "" and cookie == Client.cookie() then
        return Auth.expire(SOURCE_ID, msg)
    end
    return msg
end

local function http_error(err, res)
    local code = res and tonumber(res.code)
    if code == 403 then
        return _("纵横暂时拒绝了请求（HTTP 403，可能访问过于频繁），请过一会儿再试。")
    end
    if code == 429 then
        return _("纵横请求过于频繁，请稍后再试。")
    end
    if code and code >= 400 then
        return T(_("请求失败 (HTTP %1)"), tostring(code))
    end
    if err then return tostring(err) end
    return _("请求失败")
end

local function decode_json(raw)
    if type(raw) ~= "string" or raw == "" then
        return nil, _("纵横中文网响应无效")
    end
    local ok, data = pcall(JSON.decode, Text.stripBom(raw))
    if not ok or type(data) ~= "table" then
        return nil, _("纵横中文网响应无效")
    end
    return data
end

--- 单次 HTTP；回调可能在返回前同步触发，因此用 pending 防止旧句柄覆盖新句柄。
local function request_once(method, url, body, opts, cb)
    local state = { cancelled = false, pending = true }
    local function done(raw, err, res)
        state.pending = false
        if state.cancelled then return end
        state.job = nil
        cb(raw, err, res)
    end
    local job
    if method == "POST" then
        job = Request.post(url, body or "", opts, done)
    else
        job = Request.get(url, opts, done)
    end
    if state.pending then state.job = job end
    function state.cancel()
        state.cancelled = true
        if state.job and state.job.cancel then state.job.cancel() end
    end
    return state
end

--- 公开或软认证 GET；带 Cookie 被重定向时，公开页自动回退匿名再试。
local function web_get(url, cookie, cb, opts)
    opts = opts or {}
    local handle = { cancelled = false, active = nil }
    local function run(use_cookie)
        if handle.cancelled then return end
        local pending = true
        local inner = request_once("GET", url, nil, {
            headers = headers(use_cookie and cookie or nil, opts.referer),
            timeout = TIMEOUT,
            allow_redirects = false,
        }, function(raw, err, res)
            pending = false
            if handle.cancelled then return end
            handle.active = nil
            if raw then cb(raw, nil, res); return end
            local code = res and tonumber(res.code)
            if use_cookie and cookie and (code == 302 or code == 403) then
                if code == 302 then
                    expired(cookie, login_gone())
                end
                if opts.soft and not handle.soft_retried then
                    handle.soft_retried = true
                    run(false)
                    return
                end
            end
            cb(nil, http_error(err, res), res)
        end)
        if pending then handle.active = inner end
    end
    run(type(cookie) == "string" and cookie ~= "")
    function handle.cancel()
        handle.cancelled = true
        if handle.active and handle.active.cancel then handle.active.cancel() end
    end
    return handle
end

local function get_json(url, cookie, cb, opts)
    opts = opts or {}
    return web_get(url, cookie, function(raw, err, res)
        if not raw then cb(nil, err, res); return end
        local data, decode_err = decode_json(raw)
        if not data then cb(nil, decode_err, res); return end
        cb(data, nil, res)
    end, opts)
end

local function post_json(url, fields, cookie, cb, opts)
    opts = opts or {}
    local body = Text.formEncode(fields or {})
    local request_headers = headers(cookie, opts.referer, opts.origin)
    request_headers["Content-Type"] = "application/x-www-form-urlencoded"
    if opts.host then request_headers.Host = opts.host end
    return request_once("POST", url, body, {
        headers = request_headers,
        timeout = TIMEOUT,
        allow_redirects = false,
    }, function(raw, err, res)
        if not raw then
            local code = res and tonumber(res.code)
            if cookie and cookie ~= "" and (code == 302 or code == 401 or code == 403) then
                cb(nil, expired(cookie, login_gone()), res)
            else
                cb(nil, http_error(err, res), res)
            end
            return
        end
        local data, decode_err = decode_json(raw)
        if not data then cb(nil, decode_err, res); return end
        cb(data, nil, res)
    end)
end

local function api_error_message(wire, fallback)
    if type(wire) == "table" then
        return wire.message or wire.msg or fallback
    end
    return fallback
end

local function is_login_error(wire)
    if type(wire) ~= "table" then return false end
    local code = tonumber(wire.code)
    if code == -1 or code == -3 or code == 401 or code == 403 or code == 1403 then return true end
    local message = tostring(wire.message or wire.msg or "")
    return message:find("登录", 1, true) ~= nil or message:lower():find("login", 1, true) ~= nil
end

local function home_api(method, path, fields, cookie, cb)
    local csrf = Client.csrf(cookie)
    if not csrf then
        return defer(cb, nil, _("纵横登录 Cookie 缺少 __zhct，请在浏览器重新登录后再授权"))
    end
    fields = fields or {}
    fields.__zhct = csrf
    local url = BASE_HOMEAPI .. "/api/" .. path
    if method == "GET" then
        if next(fields) then
            url = url .. "?" .. Text.formEncode(fields)
        end
        return get_json(url, cookie, function(wire, err, res)
            if not wire then cb(nil, err, res); return end
            if is_login_error(wire) then
                cb(nil, expired(cookie, login_gone()), res)
                return
            end
            cb(wire, nil, res)
        end)
    end
    return post_json(url, fields, cookie, function(wire, err, res)
        if not wire then cb(nil, err, res); return end
        if is_login_error(wire) then
            cb(nil, expired(cookie, login_gone()), res)
            return
        end
        cb(wire, nil, res)
    end, {
        referer = BASE_HOME .. "/bookshelf",
        origin = BASE_HOME,
    })
end

local function logon_id(cookie)
    if type(cookie) ~= "string" then return nil end
    local value = cookie:match("^logon=([^;]+)") or cookie:match(";%s*logon=([^;]+)")
    if not value then return nil end
    value = Text.urlDecode(value)
    local first = value:match("^([^|]+)")
    if not first then return nil end
    local decoded = Text.base64Decode(first)
    local candidate = decoded and decoded ~= "" and Text.isValidUtf8(decoded)
        and not decoded:find("[%z\1-\31]") and decoded or first
    candidate = candidate:match("^([^|]+)") or candidate
    return candidate ~= "" and candidate or nil
end

local function account_from_wire(wire, cookie)
    if type(wire) ~= "table" then return nil end
    local user = {}
    if type(wire.result) == "table" then
        for key, value in pairs(wire.result) do user[key] = value end
    end
    if type(wire.data) == "table" then
        for key, value in pairs(wire.data) do user[key] = value end
    end
    if type(user.user) == "table" then
        for key, value in pairs(user.user) do
            if user[key] == nil then user[key] = value end
        end
    end
    if type(user.userInfo) == "table" then
        for key, value in pairs(user.userInfo) do
            if user[key] == nil then user[key] = value end
        end
    end
    local nickname = user.nickName or user.nickname or user.userName or user.username
    local id = user.userId or user.userid or user.uid or user.user_id or user.id
    if id == nil then id = logon_id(cookie) end
    if id == nil and type(nickname) == "string" and nickname ~= "" then
        id = "nick:" .. nickname
    end
    if id == nil then return nil end
    return {
        id = tostring(id),
        nickname = type(nickname) == "string" and Text.stripHtml(nickname) or nil,
    }, user
end

local function merge_response_cookies(cookie, res)
    if not res then return cookie end
    return CookieLogin.parse(cookie, Request.headerAll(res, "Set-Cookie"))
end

--- 校验新 Cookie；不修改当前保存的登录态。
function Client.loginCheckAsync(cookie, cb)
    if type(cookie) ~= "string" or cookie == "" then
        return defer(cb, nil, _("没有读到 Cookie"))
    end
    local handle = { cancelled = false, active = nil }
    local url = BASE_WWW .. "/api/user/userinfo?fat=1"
    local pending = true
    local job = request_once("GET", url, nil, {
        headers = headers(cookie, BASE_WWW .. "/"),
        timeout = TIMEOUT,
        allow_redirects = false,
    }, function(raw, err, res)
        pending = false
        if handle.cancelled then return end
        handle.active = nil
        if not raw then
            cb(nil, http_error(err, res))
            return
        end
        local wire, decode_err = decode_json(raw)
        if not wire then cb(nil, decode_err); return end
        local ok_status = tonumber(wire.status) == 1 or tonumber(wire.code) == 0
        local account = account_from_wire(wire, cookie)
        if not ok_status or not account then
            cb(nil, _("纵横账号未登录或 Cookie 已失效"))
            return
        end
        local merged = merge_response_cookies(cookie, res)
        account.cookie = merged
        if not has_csrf(merged) then
            local pending_home = true
            local home_job = request_once("GET", BASE_WWW .. "/", nil, {
                headers = headers(merged, BASE_WWW .. "/"),
                timeout = TIMEOUT,
                allow_redirects = false,
            }, function(home_raw, _home_err, home_res)
                pending_home = false
                if handle.cancelled then return end
                handle.active = nil
                if home_raw then
                    account.cookie = merge_response_cookies(account.cookie, home_res)
                end
                if not has_csrf(account.cookie) then
                    cb(nil, _("纵横登录 Cookie 缺少 __zhct，请在浏览器重新登录后再授权"))
                    return
                end
                cb(true, nil, account)
            end)
            if pending_home then handle.active = home_job end
        else
            cb(true, nil, account)
        end
    end)
    if pending then handle.active = job end
    function handle.cancel()
        handle.cancelled = true
        if handle.active and handle.active.cancel then handle.active.cancel() end
    end
    return handle
end

--- 搜索一页。
function Client.searchAsync(keyword, page_no, page_size, cb)
    local query = Text.formEncode({
        keyword = keyword,
        sort = "",
        pageNo = page_no or 1,
        pageNum = page_size or 20,
        isFromHuayu = 0,
    })
    return get_json(BASE_SEARCH .. "/search/book?" .. query, nil, function(wire, err)
        if not wire then cb(nil, err); return end
        local books, meta, map_err = Mapper.searchPage(wire)
        if not books then cb(nil, map_err); return end
        cb(books, meta)
    end, {
        referer = BASE_SEARCH .. "/s?keyword=" .. Text.urlEncode(keyword),
    })
end

--- 分类筛选配置。
function Client.storeConfAsync(cb)
    return get_json(BASE_WWW .. "/api2/catefine/storeSearchConf?bookType=0", nil, function(wire, err)
        if not wire then cb(nil, err); return end
        local config, map_err = Mapper.storeConfig(wire)
        if not config then cb(nil, map_err); return end
        cb(config)
    end, {
        referer = BASE_WWW .. "/books",
    })
end

--- 分类浏览一页。
function Client.storeSearchAsync(opts, cb)
    opts = opts or {}
    local category = tostring(opts.category or "0")
    local status = tostring(opts.status or "9")
    local subcategory = tostring(opts.subcategory or "0")
    local word = tostring(opts.word or "0")
    local vip = tostring(opts.vip or "9")
    local order = tostring(opts.order or "weekOrder")
    local fields = {
        bookType = 0,
        worksTypes = category,
        subWorksTypes = subcategory,
        totalWord = word,
        serialStatus = status,
        vip = vip,
        categoryPid = category,
        categoryId = subcategory,
        order = order,
        pageNum = opts.page or 1,
        pageSize = opts.page_size or 20,
        naodongFilter = 0,
    }
    return post_json(BASE_WWW .. "/api2/catefine/storeSearch", fields, nil, function(wire, err)
        if not wire then cb(nil, err); return end
        if tonumber(wire.code) ~= 200 and tonumber(wire.code) ~= 0 then
            cb(nil, api_error_message(wire, _("纵横书库请求失败")))
            return
        end
        local books, meta, map_err = Mapper.storePage(wire)
        if not books then cb(nil, map_err); return end
        cb(books, meta)
    end, {
        referer = BASE_WWW .. "/books",
        origin = BASE_WWW,
    })
end

--- 书籍详情 HTML。
function Client.detailAsync(book_id, cb)
    return web_get(BASE_WWW .. "/detail/" .. Text.urlEncode(tostring(book_id)), nil,
        function(html, err)
            if not html then cb(nil, err); return end
            cb(html)
        end, {
            referer = BASE_WWW .. "/",
        })
end

--- 完整目录 JSON。
function Client.tocAsync(book_id, cb)
    return post_json(BASE_BOOKAPI .. "/api/chapter/getChapterList", {
        bookId = tostring(book_id),
    }, Client.cookie(), function(wire, err)
        if not wire then cb(nil, err); return end
        if tonumber(wire.code) ~= 0 then
            cb(nil, api_error_message(wire, _("纵横目录请求失败")))
            return
        end
        cb(wire)
    end, {
        referer = BASE_READ .. "/",
        origin = BASE_READ,
    })
end

local function shelf_rows_from_wire(wire)
    local data = type(wire) == "table" and wire.data
    local shelf = type(data) == "table" and data.bookShelf
    if type(shelf) ~= "table" then return nil end
    local rows = type(shelf.data) == "table" and shelf.data or {}
    return rows, tonumber(shelf.total) or #rows
end

--- 拉取账号全部书架，跨分页并按书号去重。
function Client.shelfAsync(cookie, cb)
    cookie = cookie or Client.cookie()
    if not cookie then return defer(cb, nil, _("未登录纵横中文网")) end
    if not Client.csrf(cookie) then
        return defer(cb, nil, _("纵横登录 Cookie 缺少 __zhct，请在浏览器重新登录后再授权"))
    end
    local handle = { cancelled = false, active = nil }
    local all, seen, page = {}, {}, 1
    local function fetchPage()
        if handle.cancelled then return end
        local pending = true
        local job = home_api("POST", "bookshelf", {
            pageNum = page,
            bookType = 1,
            shelfType = -1,
        }, cookie, function(wire, err)
            pending = false
            if handle.cancelled then return end
            handle.active = nil
            if not wire then cb(nil, err); return end
            local code = tonumber(wire.code)
            if code ~= 0 and code ~= 200 then
                cb(nil, api_error_message(wire, _("纵横书架读取失败")))
                return
            end
            local rows, total = shelf_rows_from_wire(wire)
            if not rows then cb(nil, _("纵横书架响应无效")); return end
            local added = 0
            for _idx, row in ipairs(rows) do
                local id = row.bookId or row.book_id or row.bid
                local key = id and tostring(id)
                if key and not seen[key] then
                    seen[key] = true
                    all[#all + 1] = row
                    added = added + 1
                end
            end
            if #all >= total or #rows == 0 or added == 0 or page >= MAX_SHELF_PAGES then
                cb(all)
                return
            end
            page = page + 1
            fetchPage()
        end)
        if pending then handle.active = job end
    end
    fetchPage()
    function handle.cancel()
        handle.cancelled = true
        if handle.active and handle.active.cancel then handle.active.cancel() end
    end
    return handle
end

--- 加入默认书架。
function Client.addShelfAsync(book_id, cb)
    local cookie = Client.cookie()
    if not cookie then return defer(cb, nil, _("未登录纵横中文网")) end
    -- wwwapi 的 DNS 当前返回内网地址；公共网关仍按 Host 路由到该服务。
    return post_json(BASE_HOMEAPI .. "/api/user/addbookshelf", {
        bookId = tostring(book_id),
    }, cookie, function(wire, err)
        if not wire then cb(nil, err); return end
        if is_login_error(wire) then
            cb(nil, expired(cookie, login_gone()))
            return
        end
        local code = tonumber(wire.code)
        -- 实际成功码为 42，同时兼容 0 / 200。
        if code and code ~= 0 and code ~= 42 and code ~= 200 then
            cb(nil, api_error_message(wire, _("纵横书架加入失败")))
            return
        end
        cb(true)
    end, {
        host = "wwwapi.zongheng.com",
        referer = BASE_WWW .. "/detail/" .. tostring(book_id),
        origin = BASE_WWW,
    })
end

--- 从书架移除。
function Client.removeShelfAsync(book_id, cb)
    local cookie = Client.cookie()
    if not cookie then return defer(cb, nil, _("未登录纵横中文网")) end
    return home_api("POST", "delFavoritesBook", {
        idsStr = tostring(book_id),
    }, cookie, function(wire, err)
        if not wire then cb(nil, err); return end
        local code = tonumber(wire.code)
        if code and code ~= 0 and code ~= 200 then
            cb(nil, api_error_message(wire, _("纵横书架移除失败")))
            return
        end
        cb(true)
    end)
end

--- 最近阅读一页。
function Client.readFootprintPageAsync(cookie, page, cb)
    return home_api("POST", "readfootprint", {
        pageNum = page,
    }, cookie, function(wire, err)
        if not wire then cb(nil, err); return end
        local code = tonumber(wire.code)
        if code ~= 0 and code ~= 200 then
            cb(nil, api_error_message(wire, _("纵横最近阅读读取失败")))
            return
        end
        local block = type(wire.data) == "table" and wire.data.myBookReaded
        if type(block) ~= "table" then
            cb(nil, _("纵横最近阅读响应无效"))
            return
        end
        local rows = type(block.data) == "table" and block.data or {}
        cb(rows, nil, tonumber(block.total) or #rows)
    end)
end

--- 在最近阅读里查找一本书的阅读位置。
function Client.findFootprintAsync(book_id, cb)
    local cookie = Client.cookie()
    if not cookie then return defer(cb, nil, nil, { empty = true }) end
    if not Client.csrf(cookie) then
        return defer(cb, nil, _("纵横登录 Cookie 缺少 __zhct，请在浏览器重新登录后再授权"))
    end
    local handle = { cancelled = false, active = nil }
    local page, seen, total = 1, 0, nil
    local function fetchPage()
        if handle.cancelled then return end
        local pending = true
        local job = Client.readFootprintPageAsync(cookie, page, function(rows, err, page_total)
            pending = false
            if handle.cancelled then return end
            handle.active = nil
            if not rows then cb(nil, err); return end
            total = page_total or total
            local row = Mapper.footprintRow(rows, book_id)
            if row then cb(row); return end
            seen = seen + #rows
            if #rows == 0 or seen >= (total or math.huge) or page >= MAX_FOOTPRINT_PAGES then
                cb(nil, nil, { empty = true })
                return
            end
            page = page + 1
            fetchPage()
        end)
        if pending then handle.active = job end
    end
    fetchPage()
    function handle.cancel()
        handle.cancelled = true
        if handle.active and handle.active.cancel then handle.active.cancel() end
    end
    return handle
end

--- 章节级阅读进度上报。
function Client.updateFootprintAsync(book_id, chapter_id, cb)
    local cookie = Client.cookie()
    if not cookie then return defer(cb, nil, _("未登录纵横中文网")) end
    local request_headers = headers(cookie, BASE_READ .. "/chapter/" .. tostring(book_id)
        .. "/" .. tostring(chapter_id) .. ".html")
    request_headers["Content-Type"] = "application/x-www-form-urlencoded"
    return request_once("POST", BASE_READ .. "/wwwapi/footprint/trace", Text.formEncode({
        bookId = tostring(book_id),
        chapterId = tostring(chapter_id),
    }), {
        headers = request_headers,
        timeout = TIMEOUT,
        allow_redirects = false,
    }, function(raw, err, res)
        if not raw then
            local code = res and tonumber(res.code)
            if code == 302 or code == 401 or code == 403 then
                cb(nil, expired(cookie, login_gone()))
            else
                cb(nil, http_error(err, res))
            end
            return
        end
        if raw ~= "" then
            local wire = decode_json(raw)
            if wire and is_login_error(wire) then
                cb(nil, expired(cookie, login_gone()))
                return
            end
            if wire and tonumber(wire.code) and tonumber(wire.code) < 0 then
                cb(nil, api_error_message(wire, _("纵横阅读进度上报失败")))
                return
            end
        end
        cb(true)
    end)
end

local function content_from_page(page)
    if not page then return nil, _("纵横章节页面无效") end
    if page.locked then
        return nil, _("纵横 VIP 章节未购买"), "unpaid"
    end
    if page.font_mapping and page.font_mapping ~= "" then
        return nil, _("纵横 VIP 章节字体加密方式不受支持")
    end
    if page.ec == 1 then
        if not page.encrypted then return nil, _("纵横 VIP 章节解密参数缺失") end
        local plain, decrypt_err = Decrypt.decode(page.encrypted)
        if not plain then
            logger.warn("zongheng vip decrypt failed", page.book_id, page.chapter_id, decrypt_err)
            return nil, _("纵横 VIP 章节解密失败")
        end
        local text = Mapper.decodedText(plain)
        if not text then return nil, _("纵横章节内容为空") end
        return text
    end
    if not page.text or page.text == "" then
        return nil, _("纵横章节内容为空")
    end
    return page.text
end

--- 取一章正文；未购 VIP 返回 kind="unpaid"，由 Chapter.vipFetcher 处理。
function Client.contentAsync(book_id, chapter_id, cb)
    local cookie = Client.cookie()
    local url = BASE_READ .. "/chapter/" .. Text.urlEncode(tostring(book_id))
        .. "/" .. Text.urlEncode(tostring(chapter_id)) .. ".html"
    local handle = { cancelled = false, active = nil }
    local pending = true
    local job = web_get(url, cookie, function(html, err)
        pending = false
        if handle.cancelled then return end
        handle.active = nil
        if not html then cb(nil, err); return end
        local page, page_err = Mapper.chapterPage(html)
        if not page then cb(nil, page_err); return end
        local text, content_err, kind = content_from_page(page)
        if not text then cb(nil, content_err, kind); return end
        cb(text)
    end, {
        soft = true,
        referer = BASE_WWW .. "/detail/" .. tostring(book_id),
    })
    if pending then handle.active = job end
    function handle.cancel()
        handle.cancelled = true
        if handle.active and handle.active.cancel then handle.active.cancel() end
    end
    return handle
end

--- 书籍对应的论坛 id；评论接口需要。
function Client.forumInfoAsync(book_id, cb)
    return post_json(BASE_BOOKAPI .. "/api/forumsInfoByBookId", {
        bookId = tostring(book_id),
    }, nil, function(wire, err)
        if not wire then cb(nil, err); return end
        if tonumber(wire.code) ~= 0 then
            cb(nil, api_error_message(wire, _("纵横评论论坛查询失败")))
            return
        end
        local result = type(wire.result) == "table" and wire.result
        local id = result and (result.id or result.forumId)
        if id == nil then cb(nil, _("纵横评论论坛响应无效")); return end
        cb(tostring(id))
    end, {
        referer = BASE_READ .. "/",
        origin = BASE_READ,
    })
end

local function forum_get(path, params, cb)
    local query = Text.formEncode(params)
    return get_json(BASE_FORUM .. path .. "?" .. query, nil, function(wire, err)
        if not wire then cb(nil, err); return end
        local status = tonumber(wire.status)
        if status ~= 1 and status ~= 200 then
            cb(nil, api_error_message(wire, _("纵横评论接口响应无效")))
            return
        end
        local data = wire.data
        if data == nil then data = {} end
        if type(data) ~= "table" then
            cb(nil, _("纵横评论接口响应无效"))
            return
        end
        cb(data)
    end, {
        referer = BASE_READ .. "/",
    })
end

--- 本章有段评的段落哈希与数量。
function Client.paragraphCodesAsync(book_id, chapter_id, cb)
    return forum_get("/api/forums/paragraphCodes", {
        bookId = tostring(book_id),
        chapterId = tostring(chapter_id),
        fontVersion = "",
    }, cb)
end

--- 章节评论。
function Client.chapterCommentsAsync(book_id, chapter_id, forum_id, cb)
    return forum_get("/api/forums/comments", {
        bookId = tostring(book_id),
        forumId = tostring(forum_id),
        chapterId = tostring(chapter_id),
        commentsType = 0,
        fontVersion = "",
    }, cb)
end

--- 某段评论；last_thread_id 是上一页回包的 lastThreadId 游标。
function Client.paragraphCommentsAsync(book_id, chapter_id, forum_id, ref_code, ref_content, last_thread_id, cb)
    local params = {
        bookId = tostring(book_id),
        chapterId = tostring(chapter_id),
        forumId = tostring(forum_id),
        refParagraphCode = tostring(ref_code or ""),
        refChapterContent = tostring(ref_content or ""),
        commentsType = 2,
        fontVersion = "",
    }
    if last_thread_id and tostring(last_thread_id) ~= "" and tostring(last_thread_id) ~= "0" then
        params.lastThreadId = tostring(last_thread_id)
    end
    return forum_get("/api/forums/comments", params, cb)
end

Client.SOURCE_ID = SOURCE_ID
Client.BASE_WWW = BASE_WWW
Client.BASE_SEARCH = BASE_SEARCH
Client.BASE_BOOKAPI = BASE_BOOKAPI
Client.BASE_HOMEAPI = BASE_HOMEAPI
Client.BASE_READ = BASE_READ
Client.BASE_FORUM = BASE_FORUM
Client.accountFromWire = account_from_wire
Client.decodeJson = decode_json

return Client
