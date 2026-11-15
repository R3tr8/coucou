import Foundation

@main
enum RequestIdentityTests {
    static func main() {
        // isCurrent: current id accepted; old, absent and empty ids rejected
        precondition(RequestIdentity.isCurrent(pending: "req-2", presented: "req-2"))
        precondition(RequestIdentity.isCurrent(pending: "req-2", presented: "req-1") == false)   // older request
        precondition(RequestIdentity.isCurrent(pending: "req-2", presented: nil) == false)       // card without id
        precondition(RequestIdentity.isCurrent(pending: nil, presented: "req-2") == false)       // nothing pending
        precondition(RequestIdentity.isCurrent(pending: nil, presented: nil) == false)
        precondition(RequestIdentity.isCurrent(pending: "", presented: "") == false)

        // extract: valid uuid accepted; missing / wrong type / empty / oversized rejected
        let uuid = UUID().uuidString
        precondition(RequestIdentity.extract(from: ["coucou_request_id": uuid]) == uuid)
        precondition(RequestIdentity.extract(from: [:]) == nil)
        precondition(RequestIdentity.extract(from: ["coucou_request_id": 42]) == nil)
        precondition(RequestIdentity.extract(from: ["coucou_request_id": ""]) == nil)
        precondition(RequestIdentity.extract(from: ["coucou_request_id": String(repeating: "a", count: 65)]) == nil)

        // clickAllowed: ignored inside the 400 ms grace period, accepted after
        let t0 = Date(timeIntervalSince1970: 1_000)
        precondition(RequestIdentity.clickAllowed(shownAt: t0, now: t0.addingTimeInterval(0.1)) == false)
        precondition(RequestIdentity.clickAllowed(shownAt: t0, now: t0.addingTimeInterval(0.399)) == false)
        precondition(RequestIdentity.clickAllowed(shownAt: t0, now: t0.addingTimeInterval(0.401)))
        precondition(RequestIdentity.clickAllowed(shownAt: t0, now: t0.addingTimeInterval(5)))

        // responseLine: always echoes the request id; carries answers when given
        let line = RequestIdentity.responseLine(decision: "allow", requestId: "req-1")!
        let obj = try! JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: Any]
        precondition(obj["permissionDecision"] as? String == "allow")
        precondition(obj["request_id"] as? String == "req-1")
        precondition(obj["answers"] == nil)
        let withAnswers = RequestIdentity.responseLine(decision: "answer", requestId: "req-1", answers: ["Q": "A"])!
        let obj2 = try! JSONSerialization.jsonObject(with: Data(withAnswers.utf8)) as! [String: Any]
        precondition((obj2["answers"] as? [String: String]) == ["Q": "A"])

        print("Request identity: 20 cases passed")
    }
}
