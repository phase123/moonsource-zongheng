-- KOReader 只认返回控件的插件 main.lua；书源本身由旁边的 moon_source.lua 注册。
local WidgetContainer = require("ui/widget/container/widgetcontainer")

return WidgetContainer:extend{
    name = "moonsource_zongheng",
    is_doc_only = false,
}

