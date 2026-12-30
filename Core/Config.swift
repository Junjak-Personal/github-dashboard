import Foundation

/// 이 기기에만 저장하는 설정. 조직 이름과 계정은 코드에 넣지 않는다.
enum Config {
    static var org: String {
        get { UserDefaults.standard.string(forKey: "org") ?? "" }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespaces), forKey: "org") }
    }

    /// 대상 유형: "org" 또는 "user"
    static var ownerType: String {
        get { UserDefaults.standard.string(forKey: "ownerType") ?? "org" }
        set { UserDefaults.standard.set(newValue == "user" ? "user" : "org", forKey: "ownerType") }
    }

    /// gh에 로그인된 계정. 갱신할 때마다 GitHub에서 읽어 온다.
    static var me: String {
        get { UserDefaults.standard.string(forKey: "me") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "me") }
    }

    static var title: String {
        get {
            let saved = UserDefaults.standard.string(forKey: "title") ?? ""
            return saved.isEmpty ? "GH Status" : saved
        }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespaces), forKey: "title") }
    }
}
