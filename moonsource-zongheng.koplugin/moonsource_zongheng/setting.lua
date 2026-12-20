--[[--
纵横中文网账号设置。

登录来源：Moon 远程管理的浏览器 Cookie 授权，或手工粘贴 Cookie。
Cookie 只作用于 zongheng.com；校验通过后才保存。

@module moonsource_zongheng.setting
--]]

local CookieLogin = require("source.cookie_login")
local Client = require("moonsource_zongheng.client")
local _ = require("l10n").get("moonsource_zongheng")

local SOURCE_ID = "ext.zongheng"
local Setting = {}

local function loggedIn()
    return Client.cookie() ~= nil
end

local function commit(cookie, account, cb, current)
    if not account or type(account.id) ~= "string" or account.id == "" then
        cb(false, _("纵横账号标识缺失"))
        return
    end
    local settings = require("utils.settings")
    return CookieLogin.commitAccount(SOURCE_ID, cookie, account.id, function(ok, err)
        if ok then
            local cfg = settings.getSource(SOURCE_ID)
            cfg.nickname = account.nickname
            settings.saveSource(SOURCE_ID, cfg)
        end
        cb(ok, err)
    end, current)
end

---@type CookieLoginSpec
local SPEC = {
    id = SOURCE_ID,
    title = _("纵横账号"),
    cookie_title = _("纵横登录 Cookie"),
    cookie_hint = _("在浏览器登录 www.zongheng.com 后，从请求标头复制整段 Cookie"),
    logout_text = _("确定退出纵横中文网账号？"),
    loggedIn = loggedIn,
    checkAsync = Client.loginCheckAsync,
    commit = commit,
    clear = function(cfg)
        cfg.cookie, cfg.account_id, cfg.nickname = nil, nil, nil
    end,
}

function Setting.rowIcon()
    return "auto_stories"
end

---@return string, boolean
function Setting.rowStatus()
    local on = loggedIn()
    return on and _("已登录") or _("未登录 · 点此登录"), on
end

--- 浏览器扩展 payload → zongheng.com Cookie 请求头。
function Setting.fromPayload(payload)
    return CookieLogin.fromPayload(payload, "zongheng.com")
end

--- 浏览器扩展登录。
Setting.browser = {
    domain = "home.zongheng.com",
    scope = "cookie",
    -- 未登录时书架页会跳到 passport，登录完成后回本站 200；扩展才能拿到真实登录态。
    login = "https://home.zongheng.com/bookshelf",
    check = "https://home.zongheng.com/bookshelf",
    icon = "https://www.zongheng.com/favicon.ico",
    isAuthorized = function()
        return CookieLogin.authorized(SPEC)
    end,
    apply = function(payload, cb)
        local cookie = Setting.fromPayload(payload)
        if cookie == "" then
            return cb(false, _("没有读到 Cookie"))
        end
        return CookieLogin.save(SPEC, cookie, cb)
    end,
}

---@return table[]
function Setting.rows(plugin)
    local rows = {
        CookieLogin.accountRow(SPEC, {
            callback = function() CookieLogin.prompt(SPEC) end,
            off_text = _("未登录 · 点此登录"),
        }),
        CookieLogin.browserRow(),
        CookieLogin.pasteRow(SPEC),
    }
    rows[#rows + 1] = require("source.review_setting").row(SOURCE_ID, plugin)
    if loggedIn() then rows[#rows + 1] = CookieLogin.logoutRow(SPEC) end
    return rows
end

function Setting.open()
    CookieLogin.prompt(SPEC)
end

Setting.login = Setting.open
Setting.SPEC = SPEC
Setting.parseCookie = CookieLogin.parse

return Setting
