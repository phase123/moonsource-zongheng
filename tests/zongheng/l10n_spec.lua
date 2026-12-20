--[[--
插件独立词典键集与译文完整性。

@module tests.zongheng.l10n_spec
--]]

local Assert = require("support.assert")

local en = require("moonsource_zongheng.l10n.en")
local zh_TW = require("moonsource_zongheng.l10n.zh_TW")

local count = 0
for key, value in pairs(en) do
    count = count + 1
    Assert.is_true(type(key) == "string" and key ~= "")
    Assert.is_true(type(value) == "string" and value ~= "")
    Assert.not_nil(zh_TW[key])
    Assert.is_true(type(zh_TW[key]) == "string" and zh_TW[key] ~= "")
end
for key in pairs(zh_TW) do
    Assert.not_nil(en[key])
end
Assert.is_true(count > 10)

