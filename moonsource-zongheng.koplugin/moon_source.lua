--[[--
月读第三方书源描述：纵横中文网。契约见月读 examples/moonsource-demo.koplugin/moon_source.lua。
--]]

local function lazy(module)
    return setmetatable({}, {
        __index = function(_, key)
            return require(module)[key]
        end,
    })
end

--- 允许本地书和其他书源借纵横的公开段评；重复加载描述文件时不重复登记。
local function registerParagraphLender()
    local ok, Ext = pcall(require, "utils.extension")
    if not ok or type(Ext.list) ~= "function" or type(Ext.add) ~= "function" then return end
    local id = "ext.zongheng"
    local listed, items = pcall(Ext.list, "reader.paragraph_lender")
    if not listed then return end
    for _idx, item in ipairs(items) do
        if item.id == id then return end
    end
    pcall(Ext.add, "reader.paragraph_lender", {
        id = id,
        label = require("moonsource_zongheng._meta").name,
    })
end

registerParagraphLender()

return {
    api = 1,
    moon = "0.8.10",
    provides = {
        source = true,
    },
    meta = function() return require("moonsource_zongheng.source").meta() end,
    new = function() return require("moonsource_zongheng.source").new() end,
    setting = lazy("moonsource_zongheng.setting"),
}

