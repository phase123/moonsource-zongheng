--[[--
纵横设置与 Cookie 登录入口离线用例。

@module tests.zongheng.setting_spec
--]]
---@diagnostic disable: undefined-field, missing-fields, inject-field

local Assert = require("support.assert")

local cfg = {}
package.preload["utils.settings"] = function()
    return {
        getSource = function() return cfg end,
        saveSource = function() end,
    }
end
package.preload["source.review_setting"] = function()
    return {
        row = function(id, plugin)
            return function() return { id = id, plugin = plugin } end
        end,
    }
end
package.preload["moonsource_zongheng.client"] = function()
    return {
        cookie = function()
            local value = cfg.cookie
            return type(value) == "string" and value ~= "" and value or nil
        end,
        loginCheckAsync = function(_cookie, cb)
            cb(true, nil, { id = "42", nickname = "测试" })
            return { cancel = function() end }
        end,
    }
end

package.loaded["moonsource_zongheng.setting"] = nil
package.loaded["source.cookie_login"] = nil
local Setting = require("moonsource_zongheng.setting")

do
    Assert.eq(Setting.browser.domain, "home.zongheng.com")
    Assert.eq(Setting.browser.login:match("^https://([^/]+)"), Setting.browser.domain)
    Assert.eq(Setting.browser.check:match("^https://([^/]+)"), Setting.browser.domain)
    Assert.eq(Setting.rowIcon(), "auto_stories")
end

do
    local cookie = Setting.fromPayload({
        cookies = {
            { domain = ".zongheng.com", name = "SESSDATA", value = "a" },
            { domain = "www.zongheng.com", name = "__zhct", value = "token" },
            { domain = "evil.example", name = "bad", value = "x" },
            { domain = "zongheng.com.evil.net", name = "bad2", value = "x" },
        },
    })
    Assert.eq(cookie, "SESSDATA=a; __zhct=token")
    Assert.eq(Setting.parseCookie("SESSDATA=a; bad name=x; __zhct=t"), "SESSDATA=a; __zhct=t")
end

do
    cfg.cookie = nil
    local status, on = Setting.rowStatus()
    Assert.is_false(on)
    Assert.eq(status, "未登录 · 点此登录")
    local rows = Setting.rows({})
    Assert.is_true(#rows >= 3)
    local review_row = rows[#rows]
    local built = review_row(300)
    Assert.eq(built.id, "ext.zongheng")
end

do
    cfg.cookie = "logon=a; __zhct=b"
    local status, on = Setting.rowStatus()
    Assert.is_true(on)
    Assert.eq(status, "已登录")
end

