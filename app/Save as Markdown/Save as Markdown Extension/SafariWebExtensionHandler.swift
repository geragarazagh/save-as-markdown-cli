// Save as Markdown's native side: receives {title, md} from the extension and hands it to the shared delivery
// (Shared/MarkdownFile.swift): the file into the chosen folder, the chosen copy to the clipboard, the same as the
// Services helper does. Opus 5.5, 2026-11-29.
import SafariServices
import Foundation

class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let item = context.inputItems.first as? NSExtensionItem
        let msg = item?.userInfo?[SFExtensionMessageKey] as? [String: Any] ?? [:]
        var reply: [String: Any]
        do {
            let path = try MarkdownFile.deliver(title: msg["title"] as? String ?? "", md: msg["md"] as? String ?? "")
            reply = ["ok": true, "path": path ?? ""]
        } catch {
            reply = ["ok": false, "error": error.localizedDescription]
        }
        let out = NSExtensionItem()
        out.userInfo = [SFExtensionMessageKey: reply]
        context.completeRequest(returningItems: [out], completionHandler: nil)
    }
}
