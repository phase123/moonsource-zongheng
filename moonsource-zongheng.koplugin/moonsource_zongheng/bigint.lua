--[[--
无符号大整数（小端 base 65536 limb），只实现 RSA 所需的加减乘、除余和模幂。

@module moonsource_zongheng.bigint
--]]

local bit = require("bit")
local band, rshift = bit.band, bit.rshift

local Big = {}

local BASE = 65536

local function copy(a)
    local out = {}
    for i = 1, #a do out[i] = a[i] end
    return out
end

local function normalize(a)
    local n = #a
    while n > 1 and a[n] == 0 do
        a[n] = nil
        n = n - 1
    end
    if #a == 0 then a[1] = 0 end
    return a
end

function Big.from_number(n)
    n = math.floor(tonumber(n) or 0)
    if n < 0 then error("bigint: negative number") end
    local out = {}
    repeat
        out[#out + 1] = n % BASE
        n = math.floor(n / BASE)
    until n == 0
    return out
end

function Big.from_bytes(bytes)
    local out = {}
    local i = #bytes
    while i >= 1 do
        local lo = bytes:byte(i)
        local hi = i >= 2 and bytes:byte(i - 1) or 0
        out[#out + 1] = hi * 256 + lo
        i = i - 2
    end
    if #out == 0 then out[1] = 0 end
    return normalize(out)
end

function Big.to_bytes(a, size)
    local need = size or #a * 2
    local out = {}
    for i = 1, need do out[i] = 0 end
    local pos = need
    for i = 1, #a do
        local v = a[i]
        if pos >= 1 then
            out[pos] = v % 256
            pos = pos - 1
        end
        if pos >= 1 then
            out[pos] = math.floor(v / 256)
            pos = pos - 1
        end
    end
    return string.char(unpack(out))
end

function Big.is_zero(a)
    return #a == 1 and a[1] == 0
end

function Big.cmp(a, b)
    if #a ~= #b then return #a < #b and -1 or 1 end
    for i = #a, 1, -1 do
        if a[i] ~= b[i] then return a[i] < b[i] and -1 or 1 end
    end
    return 0
end

function Big.add(a, b)
    local n = math.max(#a, #b)
    local out = {}
    local carry = 0
    for i = 1, n do
        local v = (a[i] or 0) + (b[i] or 0) + carry
        if v >= BASE then
            v = v - BASE
            carry = 1
        else
            carry = 0
        end
        out[i] = v
    end
    if carry > 0 then out[n + 1] = carry end
    return out
end

--- a >= b。
function Big.sub(a, b)
    local out = {}
    local borrow = 0
    for i = 1, #a do
        local v = a[i] - (b[i] or 0) - borrow
        if v < 0 then
            v = v + BASE
            borrow = 1
        else
            borrow = 0
        end
        out[i] = v
    end
    assert(borrow == 0, "bigint: negative subtraction")
    return normalize(out)
end

function Big.mul(a, b)
    if Big.is_zero(a) or Big.is_zero(b) then return { 0 } end
    local out = {}
    for i = 1, #a + #b do out[i] = 0 end
    for i = 1, #a do
        local ai = a[i]
        if ai ~= 0 then
            for j = 1, #b do
                out[i + j - 1] = out[i + j - 1] + ai * b[j]
            end
        end
    end
    local carry = 0
    for i = 1, #out do
        local v = out[i] + carry
        out[i] = v % BASE
        carry = math.floor(v / BASE)
    end
    if carry > 0 then out[#out + 1] = carry end
    return normalize(out)
end

function Big.bit_length(a)
    local top = a[#a]
    if top == 0 then return 0 end
    local bits = (#a - 1) * 16
    while top > 0 do
        bits = bits + 1
        top = math.floor(top / 2)
    end
    return bits
end

function Big.test_bit(a, pos)
    local idx = math.floor(pos / 16) + 1
    if idx < 1 or idx > #a then return false end
    return band(rshift(a[idx], pos % 16), 1) == 1
end

function Big.shl(a, bits)
    local words = math.floor(bits / 16)
    local rem = bits % 16
    local out = {}
    for i = 1, words do out[i] = 0 end
    local carry = 0
    local factor = 2 ^ rem
    for i = 1, #a do
        local v = a[i] * factor + carry
        out[words + i] = v % BASE
        carry = math.floor(v / BASE)
    end
    while carry > 0 do
        out[#out + 1] = carry % BASE
        carry = math.floor(carry / BASE)
    end
    return normalize(out)
end

function Big.shr1(a)
    local out = {}
    local carry = 0
    for i = #a, 1, -1 do
        local v = a[i]
        out[i] = math.floor(v / 2) + carry * 32768
        carry = v % 2
    end
    return normalize(out)
end

function Big.mod(a, m)
    if Big.is_zero(m) then error("bigint: modulo by zero") end
    if Big.cmp(a, m) < 0 then return copy(a) end
    local r = copy(a)
    local shift = Big.bit_length(r) - Big.bit_length(m)
    if shift < 0 then return r end
    local d = Big.shl(m, shift)
    for k = shift, 0, -1 do
        if Big.cmp(r, d) >= 0 then r = Big.sub(r, d) end
        if k > 0 then d = Big.shr1(d) end
    end
    return normalize(r)
end

local function mod_add(a, b, m)
    local out = Big.add(a, b)
    if Big.cmp(out, m) >= 0 then out = Big.sub(out, m) end
    return out
end

local function mod_mul(a, b, m)
    if Big.is_zero(a) or Big.is_zero(b) then return { 0 } end
    local result = { 0 }
    local addend = Big.mod(a, m)
    for pos = Big.bit_length(b) - 1, 0, -1 do
        result = mod_add(result, result, m)
        if Big.test_bit(b, pos) then result = mod_add(result, addend, m) end
    end
    return result
end

function Big.modpow(base, exp, mod)
    local result = Big.from_number(1)
    local cur = Big.mod(base, mod)
    for pos = Big.bit_length(exp) - 1, 0, -1 do
        result = mod_mul(result, result, mod)
        if Big.test_bit(exp, pos) then result = mod_mul(result, cur, mod) end
    end
    return result
end

return Big
