import Foundation
import Testing
@testable import Gili

struct OpenRouterTests {
    @Test func balanceIsCreditsMinusUsage() throws {
        let data = Data(#"{"data":{"total_credits":100.5,"total_usage":25.75}}"#.utf8)
        let credits = try #require(OpenRouterCredits.parse(data, fetchedAt: .now))
        #expect(credits.balance == 74.75)
    }

    @Test func integersAlsoParse() throws {
        let data = Data(#"{"data":{"total_credits":20,"total_usage":0}}"#.utf8)
        #expect(try #require(OpenRouterCredits.parse(data, fetchedAt: .now)).balance == 20)
    }

    @Test func otherShapesAreNil() {
        #expect(OpenRouterCredits.parse(Data(#"{"error":{"code":403}}"#.utf8), fetchedAt: .now) == nil)
    }

    @Test func statusCodesMapToFailures() {
        #expect(APIRequest.failure(status: 401, service: "X") == .rejected)
        #expect(APIRequest.failure(status: 403, service: "X") == .rejected)
        #expect(APIRequest.failure(status: 429, service: "X") == .rateLimited)
        #expect(APIRequest.failure(status: 500, service: "X") == .failed("X answered 500."))
    }

    @Test func rejectedKeyNamesTheKeyKind() {
        #expect(AIUsageService.message(for: .rejected, keyKind: "management key") == "The key was refused. It must be a management key.")
    }
}
