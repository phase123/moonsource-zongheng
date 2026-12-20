--[[--
纵横已购 VIP 密文解码：合成 RSA/AES 夹具与异常输入。

@module tests.zongheng.decrypt_spec
--]]

local Assert = require("support.assert")
local Decrypt = require("moonsource_zongheng.decrypt")

local PRIVATE_KEY =
    "3082025d02010002818100cdd494a54ddc637e991f027b618db0ae5b5447a50d53439d9b95006f8e9b0b2"
    .. "6d605cf5d78057a775c0066f303ac99be189d5e6e931437299acc8d7bc565efadde68d7a22bb3439511"
    .. "16f7f29e41ab8f2bc60182d9b398e777637067034470af81d8f9f8e934aaeeaf910f2523766e08bc1e9"
    .. "1697858097b4a0f4d9a903ca5170203010001028181008355663787d3dd24555da4fec7035abe160653e"
    .. "4abf8fa06e1d414401a5531ab691ab1f2e8f74dea4528f8878d4b9f99dd28e4ad5769a9bd014a0de8f0"
    .. "ce973c4b5ba1dbaf39710330637e86b8ab92d322a8d27805d5445b55e811500e0bb56190b517941716f"
    .. "eec7168b0ce6511f18766b760a54bc6d1d282a475117f3c8979024100f3b97d25371bc99158b8a401e"
    .. "e1c6fe5eb4fb7636c0fbf491dd48241a00fe06b4f88af0f7055de8627840ddf74788161a0a3ddef687"
    .. "dd145c582f1534a2ff943024100d8327ee95b0a87c762e3e0bfbc6e290d641dc8c61a035062d64d539"
    .. "5db6aa9072142957b5d8f579337ae7815f3a737536381448677ec9999bc9b5942b6002d9d02400b2264"
    .. "37390749f41beb83829b102d84817588d93fec903e94e04a7b1906e0a7c660662efc60cfe3ad167953c"
    .. "60c634cc47bf7fda1f66d83147ce0ed7f2c25e502407d620ba85a5c6912818f97309b9f67bf946891a"
    .. "0124609c0c878601970ff12b847d9cdc7962323af0583f1b10975d8e84bb51480c7dc37d8a9418f2ad"
    .. "9529121024100b69a75fa996cef56e56e62b7d59eb7afd662b8eea23cc6943e0d4af62feab3b99c735c"
    .. "016ce4feb5520c0643cfd2ac0140a9c098822bdf99c6ea71ae56a5ae3c"

local PUBLIC_KEY =
    "30819f300d06092a864886f70d010101050003818d0030818902818100cdd494a54ddc637e991f027b618db0"
    .. "ae5b5447a50d53439d9b95006f8e9b0b26d605cf5d78057a775c0066f303ac99be189d5e6e931437299ac"
    .. "c8d7bc565efadde68d7a22bb343951116f7f29e41ab8f2bc60182d9b398e777637067034470af81d8f9f8"
    .. "e934aaeeaf910f2523766e08bc1e91697858097b4a0f4d9a903ca5170203010001"

local ENC_PRIVATE =
    "7653b2ca3e6e2423e9c90a78ea215470c96fbe83b06407518449ba71aefcbea39f3dbc4a1f07f2f56bf"
    .. "92efdbb7e536de42ae8f45cdba48e2e44173e155d0e2d9332441c15b30d8630b980acc80b420cb90bf4"
    .. "46c5a12429ca1bf2836953c24c3bfdeb9a228f2156e77f533d3c5e2542d4ab1a9f90189b3becd1a9526"
    .. "46f5a45"

local ENC_PUBLIC =
    "350ac2482fa5a3e49b95ba6d1c5a37c2a9b1fcafcb58c73d7d1bcbe15ee47a18b037b75107064920950"
    .. "2fd08eaaf273fbc4bc64003259995e8ed654d4e234224861506b68d5ff04d6a27ae811c21da7feebe1dc"
    .. "ef4ba36b41b7ab36d5cfb6bb1116c561babf7a48dfbff96e81a060cf6b701a91895f06086270e1dadd4d"
    .. "a5a11"

local CIPHERTEXT = "eF8rajQpM5sP9Qt6jx5jwsYV3+kUhfvJgaqXP1XMHVeNHOoUvSBEIM2Srer1Jl/s"
local EXPECTED = "<p>第一段 &amp; 第二段</p>\n<p>完</p>"

do
    local plain, err = Decrypt.decode({
        ciphertext = CIPHERTEXT,
        encrypted_key = ENC_PRIVATE,
        key = PRIVATE_KEY,
    })
    Assert.is_nil(err)
    Assert.eq(plain, EXPECTED)
end

do
    local plain, err = Decrypt.decode({
        ciphertext = CIPHERTEXT,
        encrypted_key = ENC_PRIVATE,
        key = PUBLIC_KEY,
    })
    Assert.is_nil(err)
    Assert.eq(plain, EXPECTED)
end

do
    local plain, err = Decrypt.decode({
        ciphertext = CIPHERTEXT,
        encrypted_key = ENC_PUBLIC,
        key = PRIVATE_KEY,
    })
    Assert.is_nil(err)
    Assert.eq(plain, EXPECTED)
end

do
    local plain, err = Decrypt.decode({
        ciphertext = CIPHERTEXT,
        encrypted_key = "not-hex",
        key = PRIVATE_KEY,
    })
    Assert.is_nil(plain)
    Assert.not_nil(err)
end

