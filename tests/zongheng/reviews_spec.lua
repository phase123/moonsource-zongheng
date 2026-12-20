--[[--
纵横段评与章节评论映射离线用例。

@module tests.zongheng.reviews_spec
--]]

local Assert = require("support.assert")
local Reviews = require("moonsource_zongheng.reviews")

local md5 = require("ffi/sha2").md5

do
    local code1 = md5("第一段文字。")
    local code2 = md5("第二段 &amp; 特殊。")
    local hotspots = Reviews.paragraphHotspots({
        { refParagraphCode = code1, count = 2 },
        { refParagraphCode = code2, count = 1 },
        { refParagraphCode = "not-a-hash", count = 9 },
        { refParagraphCode = md5("无评论"), count = 0 },
    })
    Assert.eq(#hotspots, 2)
    Assert.eq(hotspots[1].range, code1)
    Assert.eq(hotspots[1].total, 2)
end

do
    local html = [[
        <html><body>
        <h1>标题</h1>
        <p>第一段文字。</p>
        <p>第二段 &amp; 特殊。</p>
        <p>第三段。</p>
        </body></html>
    ]]
    local code = md5("第一段文字。")
    local spots = Reviews.locate({
        { range = code, total = 3 },
    }, html)
    Assert.eq(#spots, 1)
    Assert.eq(spots[1].range, code .. "#1")
    Assert.eq(Reviews.codeOfRange(spots[1].range), code)
    Assert.eq(spots[1].total, 3)
    Assert.eq(spots[1].text, "第一段文字。")
    Assert.not_nil(spots[1].pos0)
    Assert.not_nil(spots[1].pos1)
end

do
    local html = [[
        <p>第二段 &amp; 特殊。</p>
    ]]
    local code = md5("第二段 &amp; 特殊。")
    local spots = Reviews.locate({ { range = code, total = 1 } }, html)
    Assert.eq(#spots, 1)
    Assert.eq(Reviews.codeOfRange(spots[1].range), code)
end

do
    local html = [[
        <html><body>
        <p>前<b>重点</b>后。</p>
        </body></html>
    ]]
    local code = md5("前重点后。")
    local spots = Reviews.locate({ { range = code, total = 1 } }, html)
    Assert.eq(#spots, 1, "行内标签后的可见正文哈希也要能定位")
    Assert.eq(spots[1].text, "前 重点 后。")
    Assert.eq(Reviews.codeOfRange(spots[1].range), code)
end

do
    local html = [[
        <html><body>
        <h1>标题</h1>
        <p>重复段落。</p>
        <p>中间段落。</p>
        <p>重复段落。</p>
        </body></html>
    ]]
    local code = md5("重复段落。")
    local spots = Reviews.locate({ { range = code, total = 2 } }, html)
    Assert.eq(#spots, 2, "同一段原文出现多次时都要能定位")
    Assert.eq(spots[1].range, code .. "#1")
    Assert.eq(spots[2].range, code .. "#3")
    Assert.eq(spots[1].text, "重复段落。")
    Assert.eq(spots[2].text, "重复段落。")
    Assert.is_true(spots[1].pos0 ~= spots[2].pos0, "重复段落应落到各自的段序")
end

do
    local data = {
        lastThreadId = 55,
        chapterPost = {
            {
                threadId = 10,
                nickName = "读者甲",
                title = "",
                content = '<em class="emoji_em emoji_06"></em>写得真好',
                upvoteNum = 3,
                createTime = 1791604283000,
                imageUrl = "/img/a.jpeg",
                rpList = {
                    { threadId = 11, nickName = "读者乙", content = "同意", createTime = 1791604284000 },
                },
            },
        },
    }
    local page = Reviews.page(data, 0, false)
    Assert.eq(#page.items, 1)
    Assert.eq(page.items[1].id, "10")
    Assert.eq(page.items[1].author, "读者甲")
    Assert.eq(page.items[1].content, "[滑稽]写得真好")
    Assert.eq(page.items[1].likes, 3)
    Assert.eq(page.items[1].replies, 1)
    Assert.eq(page.items[1].reply_preview[1].content, "同意")
    Assert.eq(page.items[1].images[1].url, "https://forum.zongheng.com/img/a.jpeg")
    Assert.eq(page.items[1].time, 1791604283)
    Assert.is_true(page.more)
    Assert.eq(page.max_idx, 55)
end

do
    local page = Reviews.page({
        lastThreadId = 99,
        chapterPost = {
            { threadId = 20, nickName = "甲", content = "章评" },
        },
    }, 0, true)
    Assert.eq(page.items[1].content, "章评")
    Assert.eq(page.total, 1)
    Assert.is_false(page.more)
    Assert.eq(page.max_idx, 0)
end

do
    local page = Reviews.page({ chapterPost = {}, lastThreadId = 0 }, 0, false)
    Assert.eq(#page.items, 0)
    Assert.eq(page.total, 0)
    Assert.is_false(page.more)
end

do
    Assert.eq(Reviews.codeOfRange("ABCDEF#3"), "abcdef")
    Assert.eq(Reviews.codeOfRange("abcdef"), "abcdef")
end

