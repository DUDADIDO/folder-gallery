import ObjectiveC
import UIKit

/// UIKit 이 사진 앱(com.apple.mobileslideshow)에만 허락하는 탭 막대 함수(_isMinimized 등)를 이 앱에서도 쓰게 함.
/// -[UITabBar _isMinimized] 는 dispatch_once 로 "번들 ID == 사진 앱" 을 한 번 재서 전역 바이트에 저장하고 그걸 봄.
/// 그 once 토큰을 '끝남'으로, 바이트를 1로 써 둠 (혼자 쓰는 앱이라 내부 구현에 기댐). 성공하면 true
enum StockUnlock {
    private(set) static var tabBarUnlocked = false

    @discardableResult
    static func unlockTabBar() -> Bool {
        if tabBarUnlocked { return true }
        guard let method = class_getInstanceMethod(UITabBar.self, NSSelectorFromString("_isMinimized")) else { return false }
        let start = unsafeBitCast(method_getImplementation(method), to: UInt.self)
        var token: UInt?
        var flag: UInt?
        var lastPage: [UInt32: UInt] = [:]   // 레지스터 → ADRP 쪽 주소
        for i in 0..<40 {
            let pc = start + UInt(i * 4)
            let word = UnsafePointer<UInt32>(bitPattern: pc)!.pointee
            if word & 0x9F00_0000 == 0x9000_0000 {   // ADRP
                let rd = word & 0x1f
                let immlo = Int64((word >> 29) & 0x3), immhi = Int64((word >> 5) & 0x7ffff)
                var imm = (immhi << 2) | immlo
                if imm & (1 << 20) != 0 { imm -= 1 << 21 }
                lastPage[rd] = UInt(bitPattern: Int(Int64(pc & ~0xfff) + (imm << 12)))
            } else if word & 0xFFC0_0000 == 0xF940_0000 {   // LDR X, [Xn, #imm]
                let rn = (word >> 5) & 0x1f
                if token == nil, let page = lastPage[rn] { token = page + UInt((word >> 10) & 0xfff) * 8 }
            } else if word & 0xFFC0_0000 == 0x3940_0000 {   // LDRB W, [Xn, #imm]
                let rn = (word >> 5) & 0x1f
                if flag == nil, let page = lastPage[rn] { flag = page + UInt((word >> 10) & 0xfff) }
            }
            if token != nil, flag != nil { break }
        }
        guard let token, let flag, flag + 8 == token || token + 8 == flag || abs(Int(bitPattern: token) - Int(bitPattern: flag)) < 64 else { return false }
        UnsafeMutablePointer<UInt8>(bitPattern: flag)!.pointee = 1
        UnsafeMutablePointer<Int>(bitPattern: token)!.pointee = ~0   // dispatch_once 끝남 표시
        tabBarUnlocked = true
        return true
    }
}
