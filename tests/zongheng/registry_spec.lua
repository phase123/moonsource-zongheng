--[[--
Moon 第三方扩展注册表发现纵横书源。

@module tests.zongheng.registry_spec
--]]
---@diagnostic disable: undefined-field, missing-fields, inject-field

local Assert = require("support.assert")
local Config = require("support.config")

package.preload["utils.settings"] = function()
    local common = { active_source = "local" }
    return {
        get = function() return common end,
        save = function() end,
        getSource = function() return {} end,
        saveSource = function() end,
    }
end
package.preload["source.kindle"] = function()
    return { supported = function() return false end }
end

for _idx, id in ipairs({ "local", "moon" }) do
    package.loaded["source." .. id] = {
        meta = function() return { id = id, name = id, type = "book" } end,
        new = function() return { id = id } end,
    }
end

local meta_path = assert(package.searchpath("moonsource_zongheng._meta", package.path))
local plugin_root = assert(meta_path:match("^(.*)/moonsource_zongheng/_meta%.lua$"))
package.loaded["pluginloader"] = {
    enabled_plugins = {
        Config.selfPlugin(),
        { path = plugin_root },
    },
}

for _idx, name in ipairs({ "source.registry", "moonsource_zongheng.source" }) do
    package.loaded[name] = nil
end

local Registry = require("source.registry")
local list = Registry.list()
local found
for _idx, meta in ipairs(list) do
    if meta.id == "ext.zongheng" then found = meta end
end
Assert.not_nil(found)
Assert.eq(found.name, "纵横中文网")
Assert.eq(found.type, "chapter")
Assert.not_nil(Registry.external("ext.zongheng"))
local source = Registry.external("ext.zongheng").new()
Assert.eq(source.id, "ext.zongheng")
Assert.is_true(type(source.searchAsync) == "function")
Assert.is_true(type(source.paragraphHotspotsAsync) == "function")
Assert.is_true(type(source.chapterReviewHotspotsAsync) == "function")

