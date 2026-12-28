import Foundation
import Testing
import VibeDiffTestSupport
@testable import VibeDiffCore

struct CloudflareClientTests {
    private let zones = FakeGitHub.json(["success": true, "result": [["id": "z1", "name": "example.com"], ["id": "z2", "name": "home.example.com"]]])

    private func fake(_ records: [[String: Any]]) throws -> (FakeGitHub, CloudflareClient) {
        let fake = try FakeGitHub("curl")
        try fake.answer("--request GET https://api.cloudflare.com/client/v4/zones?per_page=50", zones)
        try fake.answer("dns_records?name=", FakeGitHub.json(["success": true, "result": records]))
        for method in ["POST", "PATCH"] { try fake.answer("--request \(method)", FakeGitHub.json(["success": true, "result": ["id": "r1", "type": "A"]])) }
        return (fake, CloudflareClient(token: "invented-token", environment: fake.environment, executable: fake.executable))
    }

    private func record(_ content: String, _ type: String = "A", comment: String? = CloudflareClient.mark, proxied: Bool = false) -> [String: Any] {
        ["id": "r1", "type": type, "content": content, "proxied": proxied, "comment": comment ?? NSNull()]
    }

    @Test func aNewNameGetsARecordInTheClosestDomain() async throws {
        let (fake, client) = try fake([record("hello", "TXT", comment: nil)])
        try await client.point("mac.home.example.com", to: "203.0.113.7")
        let sent = try #require(fake.calls("--request POST").first)
        #expect(sent.contains("/zones/z2/dns_records <<<") && sent.contains("\"content\":\"203.0.113.7\"") && sent.contains("\"proxied\":false"))
        #expect(fake.settings.contains("Authorization: Bearer invented-token") && !fake.calls.contains { $0.contains("invented-token") })
    }

    @Test func onlyAnotherAddressIsSent() async throws {
        let (same, first) = try fake([record("203.0.113.7")])
        try await first.point("mac.example.com", to: "203.0.113.7")
        #expect(same.calls("--request P").isEmpty)
        let (other, second) = try fake([record("203.0.113.8")])
        try await second.point("mac.example.com", to: "203.0.113.7")
        #expect(other.calls("--request PATCH").first?.contains("/zones/z1/dns_records/r1 <<<") == true)
    }

    @Test func recordsOfTheUserStay() async throws {
        for found in [record("203.0.113.8", comment: nil), record("shop.example.net", "CNAME", comment: nil), record("2001:db8::1", "AAAA", comment: nil)] {
            let (fake, client) = try fake([found])
            await #expect(throws: GitError.self) { try await client.point("mac.example.com", to: "203.0.113.7") }
            #expect(fake.calls("--request P").isEmpty)
        }
    }

    @Test func aTokenForAnotherDomainIsRefused() async throws {
        let (fake, client) = try fake([])
        try await client.check("mac.example.com")
        await #expect(throws: GitError.self) { try await client.check("mac.badexample.com") }
        try fake.answer("--request GET https://api.cloudflare.com/client/v4/zones?per_page=50", FakeGitHub.json(["success": false, "errors": [["code": 1000, "message": "Invalid API Token"]], "result": NSNull()]))
        await #expect { try await client.check("mac.example.com") } throws: { ($0 as? GitError)?.message.contains("Invalid API Token") == true }
    }

    @Test func onlyAnAddressThatOthersReachCounts() async throws {
        for good in ["203.0.113.7", "100.63.0.1", "172.32.0.1", "8.8.8.8"] { #expect(CloudflareClient.isPublic(good), "\(good)") }
        for bad in ["10.1.2.3", "100.64.0.1", "100.127.9.9", "172.31.0.1", "192.168.1.4", "127.0.0.1", "169.254.1.1", "0.0.0.0", "255.255.255.255", "2001:db8::1", "<html>", ""] { #expect(!CloudflareClient.isPublic(bad), "\(bad)") }
        let (fake, client) = try fake([])
        try fake.answer("https://ip.me", "203.0.113.7\n")
        #expect(try await client.publicAddress() == "203.0.113.7")
        try fake.answer("https://ip.me", "<html></html>")
        await #expect(throws: GitError.self) { try await client.publicAddress() }
    }
}
