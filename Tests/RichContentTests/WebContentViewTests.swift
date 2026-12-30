import WebKit
import XCTest
@testable import RichContent

/// The web view behind HTML and image parts: drops belong to the host, and failed images show their alt text.
@MainActor
final class WebContentViewTests: XCTestCase {

    private let pixel = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
    private let broken = "data:image/png;base64,AAAA"

    /// Loads `html` in a window and returns the view once its height was reported.
    private func load(_ html: String, style: RichContentStyle = .standard) async throws -> (RichWebContentView, WKWebView) {
        let view = RichWebContentView(frame: CGRect(x: 0, y: 0, width: 320, height: 200))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        window.addSubview(view)
        window.isHidden = false
        addTeardownBlock { @MainActor in window.isHidden = true }
        let webView = try XCTUnwrap(view.subviews.compactMap { $0 as? WKWebView }.first)
        let measured = expectation(description: "height reported")
        measured.assertForOverFulfill = false
        view.onHeightChange = { _ in if !webView.isLoading { measured.fulfill() } }
        view.load(html: html, style: style)
        await fulfillment(of: [measured], timeout: 30)
        return (view, webView)
    }

    private func evaluate(_ script: String, in webView: WKWebView) async throws -> String? {
        try await webView.evaluateJavaScript(script) as? String
    }

    private func dropHandlers(in view: UIView) -> Int {
        view.interactions.filter { $0 is UIDropInteraction }.count
            + (view.pasteConfiguration == nil ? 0 : 1)
            + view.subviews.map(dropHandlers).reduce(0, +)
    }

    func testDropsAreLeftToTheHost() async throws {
        let (view, _) = try await load("<img src=\"\(pixel)\" alt=\"Map\">")
        // Guards the test itself: on iPad, a plain web view does claim drops.
        if UIDevice.current.userInterfaceIdiom == .pad {
            let plain = WKWebView(frame: view.bounds)
            view.window?.addSubview(plain)
            XCTAssertGreaterThan(dropHandlers(in: plain), 0)
        }
        XCTAssertEqual(dropHandlers(in: view), 0)
    }

    func testFailedImageShowsItsAltText() async throws {
        let (_, webView) = try await load("<img src=\"\(broken)\" alt=\"Map of &lt;b&gt;the harbor\">")
        let text = try await evaluate("document.getElementById('rc-root').textContent.trim()", in: webView)
        XCTAssertEqual(text, "Map of <b>the harbor")
        let images = try await evaluate("String(document.images.length)", in: webView)
        XCTAssertEqual(images, "0")
    }

    func testBlockedImageShowsItsAltText() async throws {
        var style = RichContentStyle.standard
        style.allowsRemoteContent = false
        let (_, webView) = try await load("<img src=\"https://example.invalid/a.png\" alt=\"Chart\">", style: style)
        let text = try await evaluate("document.getElementById('rc-root').textContent.trim()", in: webView)
        XCTAssertEqual(text, "Chart")
    }

    func testLoadedImageAndImageWithoutAltTextStay() async throws {
        let (_, webView) = try await load("<img src=\"\(pixel)\" alt=\"Map\"><img src=\"\(broken)\">")
        let images = try await evaluate("String(document.images.length)", in: webView)
        XCTAssertEqual(images, "2")
        let text = try await evaluate("document.getElementById('rc-root').textContent.trim()", in: webView)
        XCTAssertEqual(text, "")
    }

    func testFailedLinkedImageKeepsItsLink() async throws {
        let (_, webView) = try await load("<a href=\"https://example.com\"><img src=\"\(broken)\" alt=\"Badge\"></a>")
        let link = try await evaluate("document.querySelector('a').textContent", in: webView)
        XCTAssertEqual(link, "Badge")
    }
}
