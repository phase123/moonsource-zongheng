--[[--
纵横中文网段评与章节评论映射。

段评热点接口只回 `refParagraphCode`（段落纯文本的 MD5）和数量；把它映射到本地章节
HTML 中对应的段落序号，再按章节可见文本顺序计算 xpointer。

@module moonsource_zongheng.reviews
--]]

local Annotations = require("book.annotations")
local Text = require("utils.text")
local _ = require("l10n").get("moonsource_zongheng")

local Reviews = {}

local BASE_FORUM = "https://forum.zongheng.com/"

local EMOJI = {
    emoji_01 = "[白眼]",
    emoji_02 = "[高兴]",
    emoji_03 = "[汗]",
    emoji_04 = "[呵呵]",
    emoji_05 = "[花花]",
    emoji_06 = "[滑稽]",
    emoji_07 = "[哭]",
    emoji_08 = "[困]",
    emoji_09 = "[冷笑]",
    emoji_10 = "[懵]",
    emoji_11 = "[亲亲]",
    emoji_12 = "[生气]",
    emoji_13 = "[受惊]",
    emoji_14 = "[调皮]",
    emoji_15 = "[委屈]",
    emoji_16 = "[笑哭]",
    emoji_17 = "[桃心]",
    emoji_18 = "[鼓掌]",
    emoji_19 = "[抠鼻]",
    emoji_20 = "[偷笑]",
}

local function clean_content(value)
    if type(value) ~= "string" then return "" end
    local text = value:gsub('<em[^>]*class="[^"]*emoji_em[^"]*emoji_(%d%d)[^"]*"[^>]*>.-</em>', function(n)
        return EMOJI["emoji_" .. n] or "[表情]"
    end)
    return Text.trim(Text.stripHtml(text):gsub("\n+", "\n"))
end

local function normalize_time(value)
    local n = tonumber(value)
    if not n or n <= 0 then return nil end
    if n > 1000000000000 then n = math.floor(n / 1000) end
    return n
end

local function image_list(value)
    if type(value) ~= "string" or value == "" then return nil end
    local out = {}
    for url in value:gmatch("[^,;]+") do
        url = Text.trim(url)
        if url ~= "" then
            out[#out + 1] = {
                url = Text.absoluteUrl(BASE_FORUM, url) or url,
                width = 0,
                height = 0,
            }
        end
    end
    return #out > 0 and out or nil
end

--- 单条评论 → Moon ParagraphReview。
function Reviews.item(row, depth)
    if type(row) ~= "table" then return nil end
    depth = depth or 0
    local title = clean_content(row.title)
    local body = clean_content(row.content)
    if title ~= "" and body ~= "" then
        body = title .. "\n" .. body
    elseif body == "" then
        body = title
    end
    if body == "" then body = _("（空评论）") end
    local item = {
        id = tostring(row.threadId or row.reviewId or row.id or ""),
        author = clean_content(row.nickName or row.userName or ""),
        content = body,
        likes = tonumber(row.upvoteNum or row.likeCount or row.upvoteCount) or 0,
        replies = tonumber(row.replyNum or row.replyCount) or 0,
        images = image_list(row.imageUrl or row.imagePre),
        time = normalize_time(row.createTime or row.lastPostTime or row.createTimestamp),
    }
    if type(row.beRepliedNickName) == "string" and row.beRepliedNickName ~= "" then
        item.reply_to = clean_content(row.beRepliedNickName)
    elseif type(row.quoteNickName) == "string" and row.quoteNickName ~= "" then
        item.reply_to = clean_content(row.quoteNickName)
    end
    local replies = type(row.rpList) == "table" and row.rpList
        or type(row.replyList) == "table" and row.replyList
    if replies then
        item.replies = math.max(item.replies or 0, #replies)
        if depth < 2 and #replies > 0 then
            local preview = {}
            for _idx, reply in ipairs(replies) do
                local value = Reviews.item(reply, depth + 1)
                if value then preview[#preview + 1] = value end
                if #preview >= 3 then break end
            end
            if #preview > 0 then item.reply_preview = preview end
        end
    end
    return item
end

--- 段落统计回包 → 带评论的段落哈希热点。
function Reviews.paragraphHotspots(data)
    local rows = type(data) == "table" and data or {}
    if type(rows.data) == "table" then rows = rows.data end
    local out = {}
    for _idx, row in ipairs(rows) do
        local code = type(row.refParagraphCode) == "string" and row.refParagraphCode:lower() or ""
        local total = tonumber(row.count) or 0
        if code ~= "" and code:match("^[0-9a-f]+$") and total > 0 then
            out[#out + 1] = { range = code, text = "", total = total }
        end
    end
    return out
end

--- 评论回包 → 一页。章节评论没有翻页；段评用 lastThreadId 作为下一批游标。
---@param data table|nil
---@param cursor integer|string|nil
---@param chapter_comments boolean|nil
---@return table
function Reviews.page(data, cursor, chapter_comments)
    local rows = type(data) == "table" and data.chapterPost or nil
    if type(rows) ~= "table" then rows = {} end
    local items = {}
    for _idx, row in ipairs(rows) do
        local item = Reviews.item(row)
        if item then items[#items + 1] = item end
    end
    if chapter_comments then
        return {
            items = items,
            total = #items,
            max_idx = 0,
            more = false,
        }
    end
    local next_cursor = tonumber(type(data) == "table" and data.lastThreadId or 0) or 0
    local current = tonumber(cursor) or 0
    local more = next_cursor > 0 and next_cursor ~= current and #items > 0
    return {
        items = items,
        total = (#items == 0 and 0 or nil),
        max_idx = more and next_cursor or 0,
        more = more,
    }
end

--- 章节 HTML 中第 n 个非空 <p> 的原文候选。
local function paragraph_candidates(html)
    local out = {}
    local n = 0
    for seg in html:gmatch("<p[%s>].-</p>") do
        local inner = seg:match("<p[^>]*>(.-)</p>") or ""
        local plain = Text.trim((Text.stripHtml(inner):gsub("\n", "")))
        if plain ~= "" then
            n = n + 1
            out[n] = {
                index = n,
                text = plain,
                raw = Text.trim(inner),
            }
        end
    end
    return out
end

local function md5(value)
    return require("ffi/sha2").md5(value):lower()
end

local function countRunes(value)
    local count, i, len = 0, 1, #value
    while i <= len do
        local byte = value:byte(i)
        i = i + (byte < 0x80 and 1 or byte < 0xe0 and 2 or byte < 0xf0 and 3 or 4)
        count = count + 1
    end
    return count
end

local function hotspotFor(paragraph, wanted, visible)
    local candidates = {
        paragraph.raw,
        paragraph.text,
        visible,
        (paragraph.raw:gsub("&quot;", '"')),
    }
    local seen = {}
    for _idx, value in ipairs(candidates) do
        local code = md5(value)
        if not seen[code] then
            seen[code] = true
            local hotspot = wanted[code]
            if hotspot then return code, hotspot end
        end
    end
    return nil
end

--- 把段落 MD5 热点映射到当前章节 HTML 的段落。
---
--- 同文段落会有相同 MD5，因此按可见正文顺序定位每个命中段落，并以 `code#段序`
--- 作为唯一 range；评论接口仍只取井号前的 MD5。
---@class ZonghengReviewHotspot
---@field range string
---@field text string|nil
---@field total integer
---@field badge string|nil
---@field heading string|nil
---@field anchor string|nil
---@class ZonghengReviewSpot
---@field range string
---@field text string
---@field total integer
---@field pos0 string
---@field pos1 string
---@field badge string
---@param hotspots ZonghengReviewHotspot[]
---@param html string
---@return ZonghengReviewSpot[]
function Reviews.locate(hotspots, html)
    if type(hotspots) ~= "table" or #hotspots == 0 or type(html) ~= "string" or html == "" then
        return {}
    end
    local paragraphs = paragraph_candidates(html)
    if #paragraphs == 0 then return {} end
    local wanted = {}
    for _idx, spot in ipairs(hotspots) do
        local code = type(spot.range) == "string" and Reviews.codeOfRange(spot.range) or ""
        if code ~= "" then wanted[code] = spot end
    end
    local flow = Annotations.flow(html)
    local cursor, out = 1, {}
    for _idx, paragraph in ipairs(paragraphs) do
        -- 与 Annotations.flow 一样按可见正文归一化：行内标签不制造空格。
        local needle = Annotations.wireMapping(paragraph.raw).text
        local hit = needle ~= "" and flow.text:find(needle, cursor, true) or nil
        if hit then
            cursor = hit + #needle
        end
        local code, hotspot = hotspotFor(paragraph, wanted, needle)
        local head = hit and flow.rune_at_byte[hit] or nil
        local tail = head and head + countRunes(needle) - 1 or nil
        if code and hotspot and head and tail and tail <= flow.count then
            local pos0 = flow.paths[flow.starts[head]] .. "." .. tostring(flow.ends[head] - 1)
            local pos1 = flow.paths[flow.starts[tail]] .. "." .. tostring(flow.ends[tail])
            out[#out + 1] = {
                range = code .. "#" .. tostring(paragraph.index),
                text = paragraph.text,
                total = hotspot.total,
                pos0 = pos0,
                pos1 = pos1,
                badge = hotspot.total > 99 and "99+" or tostring(hotspot.total),
            }
        end
    end
    return out
end

--- 从定位器 range（code#paragraphIndex）取回服务端段落哈希。
function Reviews.codeOfRange(range)
    local value = tostring(range or "")
    local code = value:match("^([0-9a-fA-F]+)#%d+$")
    return code and code:lower() or value:match("^([0-9a-fA-F]+)$")
end

Reviews.cleanContent = clean_content
Reviews.paragraphCandidates = paragraph_candidates

return Reviews
