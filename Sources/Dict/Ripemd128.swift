import Foundation

/// 标准 RIPEMD-128（供 MDict 2.0 Encrypted=2 词典解密 key_index 块使用）。
public enum Ripemd128 {
    private static let rl: [Int] = [
        0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
        7, 4, 13, 1, 10, 6, 15, 3, 12, 0, 9, 5, 2, 14, 11, 8,
        3, 10, 14, 4, 9, 15, 8, 1, 2, 7, 0, 6, 13, 11, 5, 12,
        1, 9, 11, 10, 0, 8, 12, 4, 13, 3, 7, 15, 14, 5, 6, 2,
    ]
    private static let rr: [Int] = [
        5, 14, 7, 0, 9, 2, 11, 4, 13, 6, 15, 8, 1, 10, 3, 12,
        6, 11, 3, 7, 0, 13, 5, 10, 14, 15, 8, 12, 4, 9, 1, 2,
        15, 5, 1, 3, 7, 14, 6, 9, 11, 8, 12, 2, 10, 0, 4, 13,
        8, 6, 4, 1, 3, 11, 15, 0, 5, 12, 2, 13, 9, 7, 10, 14,
    ]
    private static let sl: [UInt32] = [
        11, 14, 15, 12, 5, 8, 7, 9, 11, 13, 14, 15, 6, 7, 9, 8,
        7, 6, 8, 13, 11, 9, 7, 15, 7, 12, 15, 9, 11, 7, 13, 12,
        11, 13, 6, 7, 14, 9, 13, 15, 14, 8, 13, 6, 5, 12, 7, 5,
        11, 12, 14, 15, 14, 15, 9, 8, 9, 14, 5, 6, 8, 6, 5, 12,
    ]
    private static let sr: [UInt32] = [
        8, 9, 9, 11, 13, 15, 15, 5, 7, 7, 8, 11, 14, 14, 12, 6,
        9, 13, 15, 7, 12, 8, 9, 11, 7, 7, 12, 7, 6, 15, 13, 11,
        9, 7, 15, 11, 8, 6, 6, 14, 12, 13, 5, 14, 13, 13, 7, 5,
        15, 5, 8, 11, 14, 14, 6, 14, 6, 9, 12, 9, 12, 5, 15, 8,
    ]

    @inline(__always)
    private static func rotl(_ value: UInt32, _ shift: UInt32) -> UInt32 {
        (value << shift) | (value >> (32 - shift))
    }

    public static func digest(_ input: [UInt8]) -> [UInt8] {
        let bitLen = UInt64(input.count) &* 8
        let padLen = ((55 - (input.count % 64)) + 64) % 64 + 1
        var msg = [UInt8](repeating: 0, count: input.count + padLen + 8)
        for i in 0..<input.count { msg[i] = input[i] }
        msg[input.count] = 0x80
        for i in 0..<8 {
            msg[msg.count - 8 + i] = UInt8((bitLen >> UInt64(8 * i)) & 0xFF)
        }

        var h0: UInt32 = 0x67452301
        var h1: UInt32 = 0xEFCDAB89
        var h2: UInt32 = 0x98BADCFE
        var h3: UInt32 = 0x10325476

        var x = [UInt32](repeating: 0, count: 16)
        var off = 0
        while off < msg.count {
            for i in 0..<16 {
                let p = off + i * 4
                x[i] = UInt32(msg[p])
                    | (UInt32(msg[p + 1]) << 8)
                    | (UInt32(msg[p + 2]) << 16)
                    | (UInt32(msg[p + 3]) << 24)
            }
            var al = h0, bl = h1, cl = h2, dl = h3
            var ar = h0, br = h1, cr = h2, dr = h3

            for j in 0..<64 {
                let round = j / 16
                let fl: UInt32
                let kl: UInt32
                switch round {
                case 0:
                    fl = bl ^ cl ^ dl; kl = 0x00000000
                case 1:
                    fl = (bl & cl) | (~bl & dl); kl = 0x5A827999
                case 2:
                    fl = (bl | ~cl) ^ dl; kl = 0x6ED9EBA1
                default:
                    fl = (bl & dl) | (cl & ~dl); kl = 0x8F1BBCDC
                }
                let tl = rotl(al &+ fl &+ x[rl[j]] &+ kl, sl[j])
                al = dl; dl = cl; cl = bl; bl = tl

                let fr: UInt32
                let kr: UInt32
                switch round {
                case 0:
                    fr = (br & dr) | (cr & ~dr); kr = 0x50A28BE6
                case 1:
                    fr = (br | ~cr) ^ dr; kr = 0x5C4DD124
                case 2:
                    fr = (br & cr) | (~br & dr); kr = 0x6D703EF3
                default:
                    fr = br ^ cr ^ dr; kr = 0x00000000
                }
                let tr = rotl(ar &+ fr &+ x[rr[j]] &+ kr, sr[j])
                ar = dr; dr = cr; cr = br; br = tr
            }

            let t = h1 &+ cl &+ dr
            h1 = h2 &+ dl &+ ar
            h2 = h3 &+ al &+ br
            h3 = h0 &+ bl &+ cr
            h0 = t
            off += 64
        }

        let hs = [h0, h1, h2, h3]
        var out = [UInt8](repeating: 0, count: 16)
        for i in 0..<4 {
            out[i * 4] = UInt8(hs[i] & 0xFF)
            out[i * 4 + 1] = UInt8((hs[i] >> 8) & 0xFF)
            out[i * 4 + 2] = UInt8((hs[i] >> 16) & 0xFF)
            out[i * 4 + 3] = UInt8((hs[i] >> 24) & 0xFF)
        }
        return out
    }
}
