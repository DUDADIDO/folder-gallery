import Foundation
import LocalAuthentication
import UIKit

/// Face ID(안 되면 기기 암호)로 본인 확인
enum Auth {
    static func verify(reason: String, completion: @escaping (Bool) -> Void) {
        #if DEBUG
        // 시뮬레이터 시험용: 실행 인자로만 켬 (배포 빌드에는 없음)
        if ProcessInfo.processInfo.arguments.contains("-skipAuth") {
            DispatchQueue.main.async { completion(true) }
            return
        }
        #endif
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            let noPasscode = (error as? LAError)?.code == .passcodeNotSet
            DispatchQueue.main.async {
                // 아무 일도 안 일어난 것처럼 보이지 않게
                if noPasscode { UIViewController.topmost?.toast("기기 암호가 꺼져 있어 열 수 없어요. 설정에서 암호를 켜 주세요") }
                completion(false)
            }
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in
            DispatchQueue.main.async { completion(ok) }
        }
    }
}
