--[[--
纵横中文网响应映射离线用例。

@module tests.zongheng.mapper_spec
--]]

local Assert = require("support.assert")
local Mapper = require("moonsource_zongheng.mapper")

do
    local books, page = Mapper.searchPage({
        code = 0,
        data = {
            datas = {
                total = 25,
                pageNo = 1,
                pageSize = 20,
                list = {
                    {
                        bookId = 1380095,
                        name = "有帝族背景还开挂，我无敌了！",
                        authorName = '<font color="RED">不太</font><font color="RED">勇敢</font>',
                        serialStatus = 0,
                        catePid = 8101,
                        catePName = "玄幻奇幻",
                        cateId = 8415,
                        coverUrl = "/cover/a/b.jpeg",
                        description = "第一段\n第二段",
                        totalWord = 7196243,
                    },
                },
            },
        },
    })
    Assert.eq(#books, 1)
    Assert.eq(books[1].source_id, "ext.zongheng")
    Assert.eq(books[1].stable_id, "1380095")
    Assert.eq(books[1].title, "有帝族背景还开挂，我无敌了！")
    Assert.eq(books[1].authors, "不太勇敢")
    Assert.eq(books[1].category, "玄幻奇幻")
    Assert.eq(books[1].intro, "第一段\n第二段")
    Assert.eq(books[1].cover, "https://static.zongheng.com/upload/cover/a/b.jpeg")
    Assert.eq(books[1].meta.words, 7196243)
    Assert.is_true(page.has_more)
end

do
    local conf, err = Mapper.storeConfig({
        code = 200,
        result = {
            categoryList = {
                list = {
                    { name = "全部", paramValue = "" },
                    { name = "玄幻奇幻", paramValue = "8101", categoryList = {
                        { name = "东方玄幻", paramValue = "8415" },
                        { name = "诸天万界", paramValue = "8412" },
                    } },
                    { name = "都市", paramValue = "8103" },
                },
            },
            filtrateTypeList = {
                { paramName = "totalWord", filtrateOptionList = {
                    { name = "全部", paramValue = "0" },
                    { name = "300万字以上", paramValue = "1" },
                    { name = "100万字以上", paramValue = "2" },
                } },
                { paramName = "serialStatus", filtrateOptionList = {
                    { name = "全部", paramValue = "9" },
                    { name = "连载中", paramValue = "0" },
                    { name = "已完结", paramValue = "1" },
                } },
                { paramName = "vip", filtrateOptionList = {
                    { name = "全部", paramValue = "9" },
                    { name = "免费", paramValue = "0" },
                    { name = "VIP", paramValue = "1" },
                } },
            },
            sortOptionList = {
                { name = "热度最高", paramValue = "weekOrder" },
                { name = "总点击", paramValue = "totalClick", subSortList = {
                    { name = "总点击", paramValue = "totalClick" },
                    { name = "月点击", paramValue = "monthClick" },
                } },
            },
        },
    })
    Assert.is_nil(err)
    Assert.eq(#conf.categories, 3)
    Assert.eq(#conf.categories[2].children, 2)
    Assert.eq(conf.categories[2].children[1].id, "8415")
    Assert.eq(#conf.statuses, 3)
    Assert.eq(#conf.words, 3)
    Assert.eq(#conf.vips, 3)
    Assert.eq(#conf.sorts, 3, "排序选项合并并去重子排序")
    Assert.eq(conf.categories[1].id, "0")

    local category, status, subcategory, word, vip, order = Mapper.parseNode("8101:1", conf)
    Assert.eq(category, "8101")
    Assert.eq(status, "1")
    Assert.eq(subcategory, "0")
    Assert.eq(word, "0")
    Assert.eq(vip, "9")
    Assert.eq(order, "weekOrder")

    category, status, subcategory, word, vip, order =
        Mapper.parseNode("8101:0:8415:1:0:monthClick", conf)
    Assert.eq(category, "8101")
    Assert.eq(status, "0")
    Assert.eq(subcategory, "8415")
    Assert.eq(word, "1")
    Assert.eq(vip, "0")
    Assert.eq(order, "monthClick")

    category, status, subcategory, word, vip, order =
        Mapper.parseNode("8103:0:8415:99:99:bad", conf)
    Assert.eq(category, "8103")
    Assert.eq(status, "0")
    Assert.eq(subcategory, "0", "没有子分类的父类会丢弃旧子分类")
    Assert.eq(word, "0")
    Assert.eq(vip, "9")
    Assert.eq(order, "weekOrder")

    category, status = Mapper.parseNode("bad", conf)
    Assert.eq(category, "0")
    Assert.eq(status, "9")

    local groups, node =
        Mapper.storeGroups(conf, "8101", "0", "8415", "1", "0", "monthClick")
    Assert.eq(node, "8101:0:8415:1:0:monthClick")
    Assert.eq(#groups, 6)
    Assert.eq(groups[1].title, "分类")
    Assert.eq(groups[1].active, node)
    Assert.eq(groups[1].chips[2].id, node)
    Assert.eq(groups[1].chips[3].id, "8103:0:0:1:0:monthClick", "切换大类先清空子分类")
    Assert.eq(groups[2].title, "子分类")
    Assert.eq(groups[2].chips[2].id, node)
    Assert.eq(groups[3].chips[2].id, node)
    Assert.eq(groups[4].chips[2].id, node)
    Assert.eq(groups[5].chips[2].id, node)
    Assert.eq(groups[6].chips[3].id, node)

    local plain_groups, plain_node =
        Mapper.storeGroups(conf, "8103", "9", "0", "0", "9", "weekOrder")
    Assert.eq(plain_node, "8103:9:0:0:9:weekOrder")
    Assert.eq(#plain_groups, 5, "无子分类的大类不展示空子分类组")
    Assert.eq(plain_groups[1].active, plain_node)
end

do
    local books, page, err = Mapper.storePage({
        code = 200,
        result = {
            pageNum = 1,
            pageSize = 5,
            pageCount = 11,
            bookList = {
                {
                    bookId = 887423,
                    name = "股份的哀伤",
                    authorName = "作者",
                    serialStatus = 1,
                    cateFineId = 8101,
                    cateFineName = "玄幻奇幻",
                    picUrl = "https://static.zongheng.com/upload/cover/x.jpeg",
                    description = "简介",
                    theNewChapterId = 991,
                    theNewChapter = "最新章",
                },
            },
        },
    })
    Assert.is_nil(err)
    Assert.eq(#books, 1)
    Assert.eq(books[1].meta.status, "已完结")
    Assert.eq(books[1].meta.source.zongheng.latest_chapter_id, "991")
    Assert.eq(books[1].meta.source.zongheng.latest_chapter_name, "最新章")
    Assert.is_true(page.has_more)
    local last_books, last_page = Mapper.storePage({
        code = 200,
        result = {
            pageNum = 11,
            pageSize = 5,
            pageCount = 11,
            bookList = { { bookId = 887423, name = "股份的哀伤" } },
        },
    })
    Assert.eq(#last_books, 1)
    Assert.is_false(last_page.has_more, "pageCount 是总页数，不是总条数")
end

do
    local html = table.concat({
        '<meta data-n-head="ssr" name="og:novel:book_name" content="书名">',
        '<meta data-n-head="ssr" name="og:novel:category" content="玄幻奇幻">',
        '<meta data-n-head="ssr" name="og:novel:author" content="作者甲">',
        '<meta data-n-head="ssr" name="og:image" content="https://static.zongheng.com/upload/cover/a.jpeg">',
        '<meta data-n-head="ssr" name="og:novel:status" content="连载中">',
        '<meta data-n-head="ssr" name="og:novel:latest_chapter_name" content="第二章">',
        '<meta data-n-head="ssr" name="og:novel:latest_chapter_url" content="//read.zongheng.com/chapter/123/456.html">',
        '<script>window.__NUXT__={detail:{detailBook:{book:{description:"第一行\\u003Cbr\\u003E第二行",totalWords:12345}}}}</script>',
    }, "\n")
    local book, err = Mapper.detail(html, "123")
    Assert.is_nil(err)
    Assert.eq(book.title, "书名")
    Assert.eq(book.authors, "作者甲")
    Assert.eq(book.intro, "第一行\n第二行")
    Assert.eq(book.meta.words, 12345)
    Assert.eq(book.meta.source.zongheng.latest_chapter_id, "456")
    Assert.eq(book.meta.status, "连载中")
end

do
    local toc, err = Mapper.toc({
        code = 0,
        result = {
            chapterList = {
                {
                    tome = { tomeId = 1, tomeName = "正文" },
                    chapterViewList = {
                        { chapterId = 10, chapterName = "第一章", wordNums = 100, level = 0, everBuy = false },
                        { chapterId = 11, chapterName = "第二章", wordNums = 200, level = 1, everBuy = false },
                    },
                },
                {
                    tome = { tomeId = 2, tomeName = "作品相关" },
                    chapterViewList = {
                        { chapterId = 99, chapterName = "公告", wordNums = 10, level = 0 },
                    },
                },
            },
        },
    })
    Assert.is_nil(err)
    Assert.eq(#toc, 2)
    Assert.eq(toc[1].uid, "10")
    Assert.eq(toc[1].idx, 1)
    Assert.eq(toc[1].words, 100)
    Assert.is_false(toc[1].vip)
    Assert.is_true(toc[2].vip)
    Assert.is_nil(toc[2].paid)
    Assert.eq(toc[2].volume, "正文")
end

do
    local html = [[
        <html><body scriptsign="chapter" data-bookid="1" data-chapterid="10"
          data-vip="0" data-ec="0" data-fontmappingversion="" data-prescription="0">
        <div class="title_txtbox">第一章 起</div>
        <div class="bookinfo"><span>本章字数：<i>12</i></span></div>
        <div class="content" data-prescription="0"><p>第一段</p><p>第二段</p></div>
        </body></html>
    ]]
    local page, err = Mapper.chapterPage(html)
    Assert.is_nil(err)
    Assert.is_false(page.locked)
    Assert.eq(page.title, "第一章 起")
    Assert.eq(page.text, "第一段\n第二段")
    Assert.eq(page.word_count, 12)
end

do
    local html = [[
        <body scriptsign="chapter" data-bookid="1" data-chapterid="11" data-vip="1" data-ec="0">
        <div class="title_txtbox">第二章 续</div>
        <div class="bookinfo"><span>本章字数：<i>3000</i></span></div>
        <div class="content"><p>这是预览。</p></div>
        <div class="reader-end reader-order"><div>请先登录再阅读</div></div>
        </body>
    ]]
    local page = Mapper.chapterPage(html)
    Assert.is_true(page.vip)
    Assert.is_true(page.locked)
end

do
    local html = [[
        <body scriptsign="chapter" data-bookid="1" data-chapterid="12" data-vip="1"
          data-ec="1" data-fontmappingversion="" data-prescription="0">
        <div class="title_txtbox">第三章</div>
        <div id="ejccontent">Q0lQSEVSLg==|AAEC|BBCC</div>
        </body>
    ]]
    local page = Mapper.chapterPage(html)
    Assert.eq(page.ec, 1)
    Assert.eq(page.encrypted.ciphertext, "Q0lQSEVSLg==")
    Assert.eq(page.encrypted.key, "AAEC", "第二段是 RSA 私钥")
    Assert.eq(page.encrypted.encrypted_key, "BBCC", "第三段是 RSA 加密后的 AES 密钥")
end

do
    local books = Mapper.shelfList({
        {
            bookId = 73,
            bookName = "书架书",
            authorName = "作者乙",
            coverUrl = "https://static.zongheng.com/upload/c.jpeg",
            description = "简介",
            serialStatus = 0,
            catePname = "都市",
            updateChapterId = 88,
            updateChapterName = "第八章",
        },
    })
    Assert.eq(#books, 1)
    Assert.eq(books[1].stable_id, "73")
    Assert.eq(books[1].title, "书架书")
    Assert.eq(books[1].meta.source.zongheng.latest_chapter_id, "88")
end

do
    local row = Mapper.footprintRow({
        { bookId = 7, chapterId = 88, chapterName = "第八章" },
        { bookId = 8, chapterId = 99, chapterName = "第九章" },
    }, "8")
    Assert.not_nil(row)
    Assert.eq(row.chapter_id, "99")
    Assert.eq(row.chapter_title, "第九章")
end

