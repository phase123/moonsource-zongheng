--[[--
纵横官网已购 VIP 正文解码。

只复现官网网页已向当前登录用户下发的数据格式：
`#ejccontent` = base64(AES-ECB-PKCS7 密文) | hex(RSA 加密的密钥) | hex(RSA 密钥)。

官方 JSEncrypt 的 decrypt 在本站构建里调用 doPublic（使用模数和公钥指数）。
为了兼容同站不同时间下发的私钥格式，先按官方路径尝试公钥指数，再在确有私钥参数时尝试私钥指数。
所有输入都来自官网返回的页面，不生成密钥、不猜测权限、不调用购买接口。

@module moonsource_zongheng.decrypt
--]]

local Big = require("moonsource_zongheng.bigint")
local Aes = require("moonsource_zongheng.aes")
local Text = require("utils.text")

local Decrypt = {}

local function hexDecode(hex)
    if type(hex) ~= "string" or hex == "" or #hex % 2 ~= 0 or not hex:match("^[0-9a-fA-F]+$") then
        return nil
    end
    return (hex:gsub("%x%x", function(pair)
        return string.char(tonumber(pair, 16))
    end))
end

local function read_length(data, pos)
    local b = data:byte(pos)
    if not b then return nil end
    pos = pos + 1
    if b < 0x80 then return b, pos end
    local count = b - 0x80
    if count == 0 or count > 4 then return nil end
    local len = 0
    for _idx = 1, count do
        local byte = data:byte(pos)
        if not byte then return nil end
        len = len * 256 + byte
        pos = pos + 1
    end
    return len, pos
end

local function decode_tlv(data, pos, limit)
    local tag = data:byte(pos)
    if not tag then return nil end
    local len, value_pos = read_length(data, pos + 1)
    if not len or value_pos + len - 1 > limit then return nil end
    local value = data:sub(value_pos, value_pos + len - 1)
    local next_pos = value_pos + len
    local node = { tag = tag, value = value, start_pos = value_pos, next_pos = next_pos }
    if tag == 0x30 then
        local children = {}
        local child_pos = value_pos
        while child_pos < next_pos do
            local child, after = decode_tlv(data, child_pos, next_pos - 1)
            if not child then return nil end
            children[#children + 1] = child
            child_pos = after
        end
        node.children = children
    elseif tag == 0x03 and len > 1 and value:byte(1) == 0 and value:byte(2) == 0x30 then
        node.inner = decode_tlv(value, 2, len)
    elseif tag == 0x04 and len > 1 and value:byte(1) == 0x30 then
        node.inner = decode_tlv(value, 1, len)
    end
    return node, next_pos
end

local function integerBytes(node)
    if not node or node.tag ~= 0x02 then return nil end
    local value = node.value
    while #value > 0 and value:byte(1) == 0 do
        value = value:sub(2)
    end
    return value
end

local function find_rsa_sequence(node, depth)
    if not node or depth > 6 then return nil end
    if node.tag == 0x30 and node.children then
        local ints = {}
        for _idx, child in ipairs(node.children) do
            if child.tag == 0x02 then ints[#ints + 1] = integerBytes(child) end
        end
        if #ints == #node.children and (#ints == 9 or #ints == 2) then
            return ints
        end
        for _idx, child in ipairs(node.children) do
            local found = find_rsa_sequence(child, depth + 1)
            if found then return found end
        end
    end
    if node.inner then return find_rsa_sequence(node.inner, depth + 1) end
    return nil
end

local function keyFromHex(hex)
    local data = hexDecode(hex)
    if not data then return nil, "私钥格式无效" end
    if data:find("-----BEGIN", 1, true) then
        local body = data
            :gsub("^.-%-%-%-%-%-BEGIN[^\n]*\n", "")
            :gsub("\r", "")
            :gsub("\n", "")
            :gsub("([^%-])%-%-%-%-%-END.*$", "%1")
        data = Text.base64Decode(body)
    end
    local root = decode_tlv(data, 1, #data)
    local ints = root and find_rsa_sequence(root, 0)
    if not ints or (#ints ~= 2 and #ints ~= 9) then
        return nil, "RSA 密钥格式无效"
    end
    local key = {
        n = Big.from_bytes(ints[#ints == 2 and 1 or 2]),
        e = Big.from_bytes(ints[#ints == 2 and 2 or 3]),
    }
    if #ints == 9 then
        key.d = Big.from_bytes(ints[4])
        key.p = Big.from_bytes(ints[5])
        key.q = Big.from_bytes(ints[6])
        key.dP = Big.from_bytes(ints[7])
        key.dQ = Big.from_bytes(ints[8])
        key.qInv = Big.from_bytes(ints[9])
    end
    local bits = Big.bit_length(key.n)
    if bits < 512 or bits > 4096 or Big.is_zero(key.e) then
        return nil, "RSA 密钥参数无效"
    end
    key.modulus_bytes = math.floor((bits + 7) / 8)
    return key
end

local function rsa_private(key, c)
    if not key.d then return nil end
    local p, q = key.p, key.q
    if p and q and key.dP and key.dQ and key.qInv
        and not Big.is_zero(p) and not Big.is_zero(q) then
        local m1 = Big.modpow(Big.mod(c, p), key.dP, p)
        local m2 = Big.modpow(Big.mod(c, q), key.dQ, q)
        local m2p = Big.mod(m2, p)
        local diff
        if Big.cmp(m1, m2p) >= 0 then
            diff = Big.sub(m1, m2p)
        else
            diff = Big.add(Big.sub(p, m2p), m1)
        end
        local h = Big.mod(Big.mul(key.qInv, diff), p)
        return Big.add(Big.mul(h, q), m2)
    end
    return Big.modpow(c, key.d, key.n)
end

local function unpad_block(block)
    local n = #block
    local i = 1
    while i <= n and block:byte(i) == 0 do i = i + 1 end
    if i > n then return nil end
    i = i + 1 -- 官方 JSEncrypt 在这里跳过一个填充类型字节（01 或 02）
    while i <= n and block:byte(i) ~= 0 do i = i + 1 end
    if i >= n then return nil end
    local out = block:sub(i + 1)
    return out ~= "" and out or nil
end

--- 把 JS 字符串中每个 0..255 的代码单元按 CryptoJS.enc.Utf8.parse 编码。
local function jsUtf8ParseBytes(raw)
    local out = {}
    for i = 1, #raw do
        local b = raw:byte(i)
        if b == 0 then
            out[#out + 1] = "\0"
        elseif b < 0x80 then
            out[#out + 1] = string.char(b)
        elseif b < 0x800 then
            out[#out + 1] = string.char(0xC0 + math.floor(b / 0x40), 0x80 + b % 0x40)
        else
            out[#out + 1] = string.char(0xE0 + math.floor(b / 0x1000),
                0x80 + math.floor(b / 0x40) % 0x40, 0x80 + b % 0x40)
        end
    end
    return table.concat(out)
end

local function aes_key_from_plaintext(plaintext)
    if type(plaintext) ~= "string" or #plaintext < 2 or #plaintext % 2 ~= 0 then return nil end
    local hex = plaintext:match("^[0-9a-fA-F]+$")
    if not hex then return nil end
    local raw = hexDecode(hex)
    if not raw then return nil end
    local key = jsUtf8ParseBytes(raw)
    if #key == 16 or #key == 24 or #key == 32 then return key end
    return nil
end

local function cipherCandidates(text)
    local out, seen = {}, {}
    for _idx, raw in ipairs({
        Text.base64Decode((text:gsub("%s+", ""))),
        hexDecode((text:gsub("%s+", ""))) or "",
    }) do
        if #raw > 0 and #raw % 16 == 0 and not seen[raw] then
            seen[raw] = true
            out[#out + 1] = raw
        end
    end
    return out
end

--- 解码官网下发的已购 VIP 正文密文。
---@param encrypted { ciphertext: string, encrypted_key: string, key: string }
---@return string|nil plaintext, string|nil err
function Decrypt.decode(encrypted)
    if type(encrypted) ~= "table" then return nil, "缺少解密参数" end
    local encoded_key = encrypted.key and encrypted.key:gsub("%s+", "")
    local encoded_aes = encrypted.encrypted_key and encrypted.encrypted_key:gsub("%s+", "")
    local ciphertext = encrypted.ciphertext and encrypted.ciphertext:gsub("%s+", "")
    if not encoded_key or not encoded_aes or not ciphertext then
        return nil, "缺少解密参数"
    end
    local key, key_err = keyFromHex(encoded_key)
    if not key then return nil, key_err end
    local rsa_block = hexDecode(encoded_aes)
    if not rsa_block or #rsa_block == 0 then return nil, "RSA 密文格式无效" end
    local c = Big.from_bytes(rsa_block)
    local candidates = {}
    candidates[#candidates + 1] = Big.modpow(Big.mod(c, key.n), key.e, key.n)
    if key.d then
        local m = rsa_private(key, c)
        if m then candidates[#candidates + 1] = m end
    end
    local ciphers = cipherCandidates(ciphertext)
    if #ciphers == 0 then return nil, "AES 密文格式无效" end
    for _idx, m in ipairs(candidates) do
        local block = Big.to_bytes(m, key.modulus_bytes)
        local plaintext_key = unpad_block(block)
        local aes_key = aes_key_from_plaintext(plaintext_key)
        if aes_key then
            for _j, cipher in ipairs(ciphers) do
                local plain, aes_err = Aes.decrypt_ecb_pkcs7(cipher, aes_key)
                if plain and plain ~= "" and not plain:find("%z") and Text.isValidUtf8(plain) then
                    return plain
                end
                if not plain and aes_err then
                    -- 继续尝试另一个候选，失败详情只给调用方汇总，不暴露密钥材料。
                end
            end
        end
    end
    return nil, "解密失败"
end

Decrypt.hexDecode = hexDecode
Decrypt.keyFromHex = keyFromHex

return Decrypt
