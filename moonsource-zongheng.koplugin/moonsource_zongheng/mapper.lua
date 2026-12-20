--[[--
纵横中文网响应映射：HTTP/HTML → Moon 领域对象。

所有函数都是纯函数，不发网络、不读写设置或 SQLite，便于离线夹具测试。

@module moonsource_zongheng.mapper
--]]

local Browse = require("source.browse")
local Text = require("utils.text")
local _ = require("l10n").get("moonsource_zongheng")

local Mapper = {}

local SOURCE_ID = "ext.zongheng"
local STATIC_UPLOAD = "https://static.zongheng.com/upload"

local function idText(value)
    if type(value) == "number" then
        return string.format("%.0f", value)
    end
    if value == nil then return nil end
    local text = tostring(value)
    return text ~= "" and text or nil
end

local function cleanText(value)
    if type(value) ~= "string" then return nil end
    local text = Text.stripHtml(value)
    if text == "" then return nil end
    return text
end

local function cleanHighlighted(value)
    if type(value) ~= "string" then return nil end
    return cleanText((value:gsub("</?[Ff][Oo][Nn][Tt][^>]*>", "")))
end

local function number(value)
    local n = tonumber(value)
    return n
end

local function statusText(value)
    local code = tonumber(value)
    if code == 0 then return _("连载中") end
    if code == 1 then return _("已完结") end
    return nil
end

local function coverUrl(value)
    if type(value) ~= "string" or value == "" then return nil end
    if value:match("^https?://") then return value end
    if value:sub(1, 2) == "//" then return "https:" .. value end
    if value:sub(1, 8) == "/upload/" then return "https://static.zongheng.com" .. value end
    if value:sub(1, 1) == "/" then return STATIC_UPLOAD .. value end
    return STATIC_UPLOAD .. "/" .. value
end

local function attr(tag, name)
    if type(tag) ~= "string" then return nil end
    local escaped = name:gsub("([^%w_])", "%%%1")
    return tag:match(escaped .. '="([^"]*)"') or tag:match(escaped .. "='([^']*)'")
end

local function metaContent(html, key)
    for tag in html:gmatch("<meta[^>]+>") do
        local name = attr(tag, "name") or attr(tag, "property")
        if name == key then
            local value = attr(tag, "content")
            return value and Text.xmlDecode(value) or nil
        end
    end
    return nil
end

--- JavaScript 字符串字面量转义 → UTF-8。只解码文本，不执行任何 JS。
local function jsUnescape(raw)
    local out, i = {}, 1
    while i <= #raw do
        local ch = raw:sub(i, i)
        if ch ~= "\\" then
            out[#out + 1] = ch
            i = i + 1
        else
            local esc = raw:sub(i + 1, i + 1)
            if esc == "u" and raw:sub(i + 6, i + 7) == "\\u" then
                local hi = tonumber(raw:sub(i + 2, i + 5), 16)
                local lo = tonumber(raw:sub(i + 8, i + 11), 16)
                if hi and lo and hi >= 0xD800 and hi <= 0xDBFF and lo >= 0xDC00 and lo <= 0xDFFF then
                    out[#out + 1] = Text.utf8char(0x10000 + (hi - 0xD800) * 0x400 + (lo - 0xDC00))
                    i = i + 12
                else
                    out[#out + 1] = esc
                    i = i + 2
                end
            elseif esc == "u" then
                local cp = tonumber(raw:sub(i + 2, i + 5), 16)
                if cp then
                    out[#out + 1] = Text.utf8char(cp)
                    i = i + 6
                else
                    out[#out + 1] = esc
                    i = i + 2
                end
            elseif esc == "n" then out[#out + 1], i = "\n", i + 2
            elseif esc == "r" then out[#out + 1], i = "\r", i + 2
            elseif esc == "t" then out[#out + 1], i = "\t", i + 2
            elseif esc == "b" then out[#out + 1], i = "\b", i + 2
            elseif esc == "f" then out[#out + 1], i = "\f", i + 2
            elseif esc == "x" then
                local cp = tonumber(raw:sub(i + 2, i + 3), 16)
                out[#out + 1] = cp and string.char(cp) or "x"
                i = i + (cp and 4 or 2)
            elseif esc == "" then
                out[#out + 1] = "\\"
                i = i + 1
            else
                out[#out + 1] = esc
                i = i + 2
            end
        end
    end
    return table.concat(out)
end

--- 从 JavaScript 字符串字面量的起始引号后读取到闭合引号。
local function quotedJsString(text, start_pos)
    local out, i = {}, start_pos
    while i <= #text do
        local ch = text:sub(i, i)
        if ch == '"' then
            return table.concat(out), i + 1
        elseif ch == "\\" then
            out[#out + 1] = ch
            local next_ch = text:sub(i + 1, i + 1)
            if next_ch == "" then break end
            out[#out + 1] = next_ch
            i = i + 2
        else
            out[#out + 1] = ch
            i = i + 1
        end
    end
    return nil
end

local function zonghengMeta(extra)
    return { source = { zongheng = extra or {} } }
end

local function bookFromRow(row, cover_field, cover_prefix)
    if type(row) ~= "table" then return nil end
    local id = idText(row.bookId or row.book_id or row.bid)
    if not id then return nil end
    local title = cleanHighlighted(row.name or row.bookName or row.title)
    if not title then return nil end
    local authors = cleanHighlighted(row.authorName or row.author or row.authors) or ""
    local category = cleanText(row.catePName or row.cateFineName or row.categoryName
        or row.cateName or row.shortName)
    local intro = cleanText(row.description or row.intro) or ""
    local cover = coverUrl(row[cover_field or "picUrl"] or row.coverUrl or row.picUrl
        or row.coverUrlNonLogo or row.bookCover)
    local words = number(row.totalWord or row.totalWords or row.total_words)
    local latest_id = idText(row.chapterId or row.theNewChapterId
        or row.updateChapterId or row.lastChapterId)
    local latest_name = cleanText(row.theNewChapter or row.chapterName
        or row.updateChapterName or row.lastChapterName)
    local meta = zonghengMeta({
        author_id = idText(row.authorId),
        category_id = idText(row.cateFineId or row.catePid),
        subcategory_id = idText(row.cateId),
        serial_status = number(row.serialStatus),
        latest_chapter_id = latest_id,
        latest_chapter_name = latest_name,
        updated_at = row.updateTime or row.chapterUpdateTime,
        price = number(row.price),
    })
    meta.words = words
    meta.status = statusText(row.serialStatus)
    return {
        source_id = SOURCE_ID,
        stable_id = id,
        title = title,
        authors = authors,
        category = category,
        intro = intro,
        cover = cover,
        meta = meta,
    }
end

--- 搜索结果单行 → Book。
function Mapper.searchBook(row)
    return bookFromRow(row, "coverUrl")
end

--- 搜索结果页。
---@return Book[]|nil books, table|nil page, string|nil err
function Mapper.searchPage(wire)
    if type(wire) ~= "table" or tonumber(wire.code) ~= 0 then
        return nil, nil, _("纵横中文网响应无效")
    end
    local datas = type(wire.data) == "table" and wire.data.datas
    if type(datas) ~= "table" or type(datas.list) ~= "table" then
        return nil, nil, _("纵横中文网响应无效")
    end
    local books = {}
    for _idx, row in ipairs(datas.list) do
        local book = Mapper.searchBook(row)
        if book then books[#books + 1] = book end
    end
    local total = tonumber(datas.total) or #books
    local page_no = tonumber(datas.pageNo) or 1
    local page_size = tonumber(datas.pageSize) or (#books > 0 and #books or 20)
    return books, {
        total = total,
        page_no = page_no,
        page_size = page_size,
        has_more = #books > 0 and page_no * page_size < total,
    }
end

local function options(rows, default_id)
    local out = {}
    for _idx, row in ipairs(type(rows) == "table" and rows or {}) do
        local id = row.paramValue
        if id == nil or tostring(id) == "" then id = default_id end
        if id ~= nil and tostring(id) ~= "" then
            id = tostring(id)
            out[#out + 1] = { id = id, title = cleanText(row.name) or id }
        end
    end
    return out
end

local function filterRows(result, name)
    for _idx, group in ipairs(type(result.filtrateTypeList) == "table" and result.filtrateTypeList or {}) do
        if group.paramName == name then return group.filtrateOptionList end
    end
    return nil
end

local function appendSorts(out, seen, rows)
    for _idx, row in ipairs(type(rows) == "table" and rows or {}) do
        local id = row.paramValue and tostring(row.paramValue) or ""
        if id ~= "" and not seen[id] then
            seen[id] = true
            out[#out + 1] = { id = id, title = cleanText(row.name) or id }
        end
        appendSorts(out, seen, row.subSortList)
    end
end

--- 分类筛选配置。
---@return table|nil config, string|nil err
function Mapper.storeConfig(wire)
    local result = type(wire) == "table" and (wire.result or wire.data or wire)
    if type(result) ~= "table" then return nil, _("纵横中文网响应无效") end
    local categories = {}
    local raw_categories = type(result.categoryList) == "table"
        and result.categoryList.list or nil
    for _idx, row in ipairs(type(raw_categories) == "table" and raw_categories or {}) do
        local id = row.paramValue
        if id == nil or tostring(id) == "" then id = "0" end
        id = tostring(id)
        categories[#categories + 1] = {
            id = id,
            title = cleanText(row.name) or id,
            children = options(row.categoryList, nil),
        }
    end
    local statuses = options(filterRows(result, "serialStatus"), "9")
    local words = options(filterRows(result, "totalWord"), "0")
    local vips = options(filterRows(result, "vip"), "9")
    local sorts, seen_sort = {}, {}
    appendSorts(sorts, seen_sort, result.sortOptionList)
    if #categories == 0 then
        categories = { { id = "0", title = _("全部"), children = {} } }
    end
    if #statuses == 0 then
        statuses = {
            { id = "9", title = _("全部") },
            { id = "0", title = _("连载中") },
            { id = "1", title = _("已完结") },
        }
    end
    if #words == 0 then words = { { id = "0", title = _("全部") } } end
    if #vips == 0 then vips = { { id = "9", title = _("全部") } } end
    if #sorts == 0 then
        sorts = {
            { id = "weekOrder", title = _("热度最高") },
            { id = "totalWord", title = _("字数最多") },
            { id = "updateTime", title = _("最近更新") },
            { id = "totalFavorite", title = _("总收藏") },
        }
    end
    return {
        categories = categories,
        statuses = statuses,
        words = words,
        vips = vips,
        sorts = sorts,
    }
end

local function hasChip(list, id)
    if type(list) ~= "table" or id == nil then return false end
    for _idx, row in ipairs(list) do
        if row.id == id then return true end
    end
    return false
end

local function categoryChildren(config, category)
    for _idx, row in ipairs(config.categories or {}) do
        if row.id == category then return type(row.children) == "table" and row.children or {} end
    end
    return {}
end

--- 解析浏览节点：`分类:状态:子分类:字数:VIP:排序`。
--- 兼容旧节点 `分类:状态`；未知字段分别回退到默认值。
function Mapper.parseNode(node, config)
    local sorts = config.sorts or {}
    local default_order = sorts[1] and sorts[1].id or "weekOrder"
    local category, status, subcategory, word, vip, order = "0", "9", "0", "0", "9", default_order
    if type(node) == "string" then
        local cat, st, sub, w, member, sort = node:match(
            "^(%d+):(%d+):(%d+):(%d+):(%d+):([%w_%-]+)$")
        if not cat then
            cat, st = node:match("^(%d+):(%d+)$")
        end
        if cat then
            if hasChip(config.categories, cat) then category = cat end
            if hasChip(config.statuses, st) then status = st end
            local children = categoryChildren(config, category)
            if hasChip(children, sub) then subcategory = sub end
            if hasChip(config.words, w) then word = w end
            if hasChip(config.vips, member) then vip = member end
            if sort and hasChip(config.sorts, sort) then order = sort end
        end
    end
    return category, status, subcategory, word, vip, order
end

local function storeNode(category, status, subcategory, word, vip, order)
    return table.concat({ category, status, subcategory, word, vip, order }, ":")
end

--- 生成可组合的筛选组；每个 chip 的 id 都带入其余筛选项的当前值。
function Mapper.storeGroups(config, category, status, subcategory, word, vip, order)
    category = category or "0"
    status = status or "9"
    subcategory = subcategory or "0"
    word = word or "0"
    vip = vip or "9"
    order = order or (config.sorts and config.sorts[1] and config.sorts[1].id or "weekOrder")
    local node = storeNode(category, status, subcategory, word, vip, order)
    local groups = {}
    local function addGroup(rows, title, build)
        local chips = {}
        for _idx, row in ipairs(rows or {}) do
            chips[#chips + 1] = { id = build(row), title = row.title }
        end
        if #chips > 0 then
            local group = Browse.group(chips, node)
            group.title = title
            groups[#groups + 1] = group
        end
    end
    addGroup(config.categories, _("分类"), function(row)
        local next_sub = row.id == category and subcategory or "0"
        return storeNode(row.id, status, next_sub, word, vip, order)
    end)
    local children = categoryChildren(config, category)
    if #children > 0 then
        local child_rows = { { id = "0", title = _("全部") } }
        for _idx, row in ipairs(children) do child_rows[#child_rows + 1] = row end
        addGroup(child_rows, _("子分类"), function(row)
            return storeNode(category, status, row.id, word, vip, order)
        end)
    end
    addGroup(config.statuses, _("状态"), function(row)
        return storeNode(category, row.id, subcategory, word, vip, order)
    end)
    addGroup(config.words, _("字数"), function(row)
        return storeNode(category, status, subcategory, row.id, vip, order)
    end)
    addGroup(config.vips, _("会员"), function(row)
        return storeNode(category, status, subcategory, word, row.id, order)
    end)
    addGroup(config.sorts, _("排序"), function(row)
        return storeNode(category, status, subcategory, word, vip, row.id)
    end)
    return groups, node
end

--- 浏览结果页。
---@return Book[]|nil books, table|nil page, string|nil err
function Mapper.storePage(wire)
    local result = type(wire) == "table" and (wire.result or wire.data)
    if type(result) ~= "table" or type(result.bookList) ~= "table" then
        return nil, nil, _("纵横中文网响应无效")
    end
    local books = {}
    for _idx, row in ipairs(result.bookList) do
        local book = bookFromRow(row, "picUrl")
        if book then books[#books + 1] = book end
    end
    local page_no = tonumber(result.pageNum) or 1
    local page_size = tonumber(result.pageSize) or (#books > 0 and #books or 20)
    local pages = tonumber(result.pageCount)
    return books, {
        total = pages or #books,
        page_no = page_no,
        page_size = page_size,
        has_more = #books > 0 and (pages == nil or page_no < pages),
    }
end

--- 书架单行 → Book。
function Mapper.shelfBook(row)
    return bookFromRow(row, "coverUrl")
end

--- 书架列表。
function Mapper.shelfList(rows)
    local books = {}
    for _idx, row in ipairs(type(rows) == "table" and rows or {}) do
        local book = Mapper.shelfBook(row)
        if book then books[#books + 1] = book end
    end
    return books
end

--- 详情页 → Book。
function Mapper.detail(html, book_id)
    if type(html) ~= "string" or html == "" then return nil, _("纵横中文网响应无效") end
    local title = metaContent(html, "og:novel:book_name")
    if not title or title == "" then
        return nil, _("无法解析书籍信息")
    end
    local category = metaContent(html, "og:novel:category")
    local authors = metaContent(html, "og:novel:author") or ""
    local cover = coverUrl(metaContent(html, "og:image"))
    local status = metaContent(html, "og:novel:status")
    local latest_name = metaContent(html, "og:novel:latest_chapter_name")
    local latest_url = metaContent(html, "og:novel:latest_chapter_url")
    local latest_id = latest_url and latest_url:match("/chapter/%d+/(%d+)%.html")
    local update_time = metaContent(html, "og:novel:update_time")
    local start = html:find("detailBook:", 1, true)
    local chunk = start and html:sub(start, math.min(#html, start + 24000)) or ""
    local desc_start = chunk:find('description:"', 1, true)
    local raw_description = desc_start
        and quotedJsString(chunk, desc_start + #'description:"')
    local description = raw_description and Text.stripHtml(jsUnescape(raw_description)) or nil
    local total_words = tonumber(chunk:match("totalWords:(%d+)"))
    local meta = zonghengMeta({
        latest_chapter_id = latest_id and idText(latest_id) or nil,
        latest_chapter_name = latest_name and cleanText(latest_name) or nil,
        updated_at = update_time,
    })
    meta.status = status
    meta.words = total_words
    return {
        source_id = SOURCE_ID,
        stable_id = idText(book_id),
        title = Text.xmlDecode(title),
        authors = Text.xmlDecode(authors),
        category = category and Text.xmlDecode(category) or nil,
        intro = description or "",
        cover = cover,
        meta = meta,
    }
end

--- 完整目录接口 → BookChapter[]。
---@return BookChapter[]|nil toc, string|nil err
function Mapper.toc(wire)
    if type(wire) ~= "table" or tonumber(wire.code) ~= 0 then
        return nil, _("纵横目录响应无效")
    end
    local result = wire.result
    local volumes = type(result) == "table" and result.chapterList
    if type(volumes) ~= "table" then return nil, _("纵横目录响应无效") end
    local toc = {}
    for _idx, volume in ipairs(volumes) do
        local tome = type(volume.tome) == "table" and volume.tome or {}
        local tome_name = cleanText(tome.tomeName)
        if tome_name ~= "作品相关" then
            for _j, row in ipairs(type(volume.chapterViewList) == "table" and volume.chapterViewList or {}) do
                local uid = idText(row.chapterId)
                local title = cleanText(row.chapterName)
                if uid and title then
                    local vip = tonumber(row.level) ~= nil and tonumber(row.level) ~= 0
                    toc[#toc + 1] = {
                        idx = #toc + 1,
                        uid = uid,
                        title = title,
                        origin = uid,
                        words = number(row.wordNums or row.wordCount),
                        vip = vip,
                        paid = vip and row.everBuy == true or nil,
                        volume = tome_name ~= "" and tome_name or nil,
                    }
                end
            end
        end
    end
    return toc
end

--- HTML → 纯文本，保留段落换行。
function Mapper.chapterText(html)
    if type(html) ~= "string" or html == "" then return nil end
    local text = Text.stripHtml(html)
    if text == "" then return nil end
    return text
end

local function find_div_by_class(html, classname)
    local needle = classname
    local pos = 1
    while true do
        local open = html:find("<div", pos, true)
        if not open then return nil end
        local close = html:find(">", open + 4, true)
        if not close then return nil end
        local tag = html:sub(open, close)
        local class = attr(tag, "class")
        local matched = false
        if class then
            for token in class:gmatch("%S+") do
                if token == needle then matched = true; break end
            end
        end
        if matched then
            local depth, p = 1, close + 1
            while depth > 0 do
                local next_open = html:find("<div", p, true)
                local next_close = html:find("</div>", p, true)
                if not next_close then return nil end
                if next_open and next_open < next_close then
                    depth, p = depth + 1, next_open + 4
                else
                    depth, p = depth - 1, next_close + 6
                    if depth == 0 then
                        return tag, html:sub(close + 1, next_close - 1)
                    end
                end
            end
        end
        pos = close + 1
    end
end

local function utf8Length(text)
    return text and #Text.chars(text) or 0
end

--- 章节页 → 页面状态。锁定页不返回可缓存正文。
---@return table|nil page, string|nil err
function Mapper.chapterPage(html)
    if type(html) ~= "string" or html == "" then
        return nil, _("纵横章节页面无效")
    end
    local body_tag = html:match("<body[^>]*>") or ""
    local script_sign = attr(body_tag, "scriptsign")
    if script_sign ~= "chapter" then
        return nil, _("纵横章节页面无效")
    end
    local _content_tag, content_html = find_div_by_class(html, "content")
    local ejc_html = html:match('<div[^>]*id="ejccontent"[^>]*>(.-)</div>')
    local title_html = html:match('<div class="title_txtbox">(.-)</div>') or ""
    local title = Text.stripHtml(title_html)
    local vip = attr(body_tag, "data-vip") == "1"
    local ec = tonumber(attr(body_tag, "data-ec") or "0") or 0
    local font_mapping = attr(body_tag, "data-fontmappingversion") or ""
    local prescription = attr(body_tag, "data-prescription") or ""
    local mc = attr(body_tag, "data-mc") or ""
    local word_text = (html:match("本章字数：%s*<i>([%d,]+)</i>") or ""):gsub(",", "")
    local word_count = tonumber(word_text)
    local plain = content_html and Mapper.chapterText(content_html) or nil
    local explicit_lock = html:find("reader%-order") ~= nil
        or html:find("order%-login") ~= nil
        or html:find('id="Jorder%-one"') ~= nil
        or html:find("本章节为VIP章节", 1, true) ~= nil
        or html:find("需要订阅才可以继续阅读", 1, true) ~= nil
        or html:find("订阅本章", 1, true) ~= nil
    local locked = explicit_lock
    if not locked and vip and ec ~= 1 and word_count and word_count > 0
        and utf8Length(plain) * 100 < word_count * 60 then
        locked = true
    end
    local encrypted
    if ec == 1 and ejc_html then
        -- 官网格式：AES 正文密文 | RSA 私钥 | RSA 加密后的 AES 密钥。
        local ciphertext, key, encrypted_key = ejc_html:match("^%s*(.-)%s*|%s*(.-)%s*|%s*(.-)%s*$")
        if ciphertext and encrypted_key and key then
            encrypted = {
                ciphertext = (ciphertext:gsub("[\r\n]", "")),
                key = key,
                encrypted_key = encrypted_key,
            }
        end
    end
    return {
        book_id = idText(attr(body_tag, "data-bookid")),
        chapter_id = idText(attr(body_tag, "data-chapterid")),
        title = title,
        text = plain,
        word_count = word_count,
        vip = vip,
        ec = ec,
        font_mapping = font_mapping,
        prescription = prescription,
        mc = mc,
        encrypted = encrypted,
        locked = locked,
    }
end

--- 已解码的正文 HTML/纯文本 → 可交给 Chapter.vipFetcher 的纯文本。
function Mapper.decodedText(value)
    if type(value) ~= "string" or value == "" then return nil end
    local _tag, inner = find_div_by_class(value, "content")
    return Mapper.chapterText(inner or value)
end

--- 阅读足迹行 → 书籍及章节位置。
function Mapper.footprintRow(rows, book_id)
    local wanted = tostring(book_id)
    for _idx, row in ipairs(type(rows) == "table" and rows or {}) do
        local id = idText(row.bookId or row.book_id or row.bid)
        if id == wanted then
            local chapter_id = idText(row.chapterId or row.readChapterId or row.chapter_id)
            if chapter_id then
                return {
                    book_id = id,
                    chapter_id = chapter_id,
                    chapter_title = cleanText(row.chapterName or row.readChapterName),
                    chapter_level = number(row.chapterLevel),
                }
            end
            return nil
        end
    end
    return nil
end

Mapper.SOURCE_ID = SOURCE_ID
Mapper.jsUnescape = jsUnescape
Mapper.findDivByClass = find_div_by_class

return Mapper
