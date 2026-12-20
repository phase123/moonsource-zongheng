--[[--
插件根描述表与元信息契约。

@module tests.zongheng.meta_spec
--]]

local Assert = require("support.assert")

local root = debug.getinfo(1, "S").source:match("^@(.*)/tests/zongheng/meta_spec%.lua$")
Assert.not_nil(root)

local descriptor = root .. "/moonsource-zongheng.koplugin/moon_source.lua"
local desc = assert(dofile(descriptor))
Assert.eq(desc.api, 1)
Assert.eq(desc.moon, "0.8.10", "声明所需的最低 Moon 版本")
Assert.is_true(desc.provides.source)
Assert.is_true(type(desc.meta) == "function")
Assert.is_true(type(desc.new) == "function")
Assert.not_nil(desc.setting)

local meta = desc.meta()
Assert.eq(meta.id, "ext.zongheng")
Assert.eq(meta.name, "纵横中文网")
Assert.eq(meta.type, "chapter")
local source = desc.new()
Assert.eq(source.id, "ext.zongheng")
Assert.is_true(type(source.searchAsync) == "function")
Assert.is_true(type(source.paragraphHotspotsAsync) == "function")
Assert.is_true(type(source.chapterReviewHotspotsAsync) == "function")
Assert.is_true(type(source.paragraphReviewPageAsync) == "function")

local Ext = require("utils.extension")
local function lenderCount()
    local count = 0
    for _idx, item in ipairs(Ext.list("reader.paragraph_lender")) do
        if item.id == "ext.zongheng" then count = count + 1 end
    end
    return count
end
Assert.eq(lenderCount(), 1)
dofile(descriptor)
Assert.eq(lenderCount(), 1, "重复加载书源描述时不重复登记段评来源")

