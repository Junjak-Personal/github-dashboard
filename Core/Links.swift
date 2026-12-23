import Foundation

/// github.com 주소만 연다
func github(_ text: String) -> URL? {
    guard let url = URL(string: text), url.scheme == "https", url.host == "github.com" else { return nil }
    return url
}
