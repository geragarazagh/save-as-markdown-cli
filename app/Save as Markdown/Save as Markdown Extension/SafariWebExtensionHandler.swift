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
            // A right click on a selection, no save: where the text comes from, for the Services helper (selection.js).
            if let selection = msg["selection"] as? [String: Any] { try PageSource.hand(selection) }
            else if let id = msg["forget"] as? String { PageSource.forget(id) }
            guard msg["md"] != nil else { return answer(["ok": true], context) }
            let path = try MarkdownFile.deliver(title: msg["title"] as? String ?? "", md: msg["md"] as? String ?? "")
            reply = ["ok": true, "path": path ?? ""]
        } catch {
            reply = ["ok": false, "error": error.localizedDescription]
        }
        answer(reply, context)
    }

    private func answer(_ reply: [String: Any], _ context: NSExtensionContext) {
        let out = NSExtensionItem()
        out.userInfo = [SFExtensionMessageKey: reply]
        context.completeRequest(returningItems: [out], completionHandler: nil)
    }
}
