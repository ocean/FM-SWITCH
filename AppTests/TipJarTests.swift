// StoreKit's test session only runs against an iPhone or iPad app. The Mac's tips are a link.
#if os(iOS)
    import StoreKit
    import StoreKitTest
    import Testing

    @testable import FMSwitch

    /// Tips from FMSwitch.storekit, bought without the App Store's sheet.
    ///
    /// The time limit fails a purchase that's waiting on a prompt nobody will answer, rather than
    /// leaving CI to run until GitHub stops it hours later.
    @MainActor
    @Suite(.serialized, .timeLimit(.minutes(1)))
    struct TipJarTests {
        private let session: SKTestSession

        init() async throws {
            session = try SKTestSession(configurationFileNamed: "FMSwitch")
            session.disableDialogs = true
            session.clearTransactions()
        }

        /// Buys through the test session rather than `Product.purchase`, which on a simulator
        /// that's never been signed in to an Apple Account, as CI's never are, asks to sign in and
        /// waits for an answer that never comes.
        private func purchase(_ product: Product) async throws -> Product.PurchaseResult {
            .success(.verified(try await session.buyProduct(identifier: product.id)))
        }

        @Test func listsTheThreeTipsSmallestFirst() async {
            let tipJar = TipJar()
            await tipJar.load()
            #expect(tipJar.tips.map(\.id) == Tips.productIDs)
            #expect(tipJar.status == .ready)
        }

        @Test func thanksThePersonForATip() async throws {
            let tipJar = TipJar()
            await tipJar.load()
            let tip = try #require(tipJar.tips.first)
            await tipJar.buy(tip, with: purchase)
            #expect(tipJar.status == .thanked)
            // Finished, so the App Store doesn't hand it back next time the app opens.
            var unfinished = 0
            for await result in StoreKit.Transaction.unfinished where result.unsafePayloadValue.productID == tip.id {
                unfinished += 1
            }
            #expect(unfinished == 0)
        }

        @Test func saysSoWhenTheAppStoreFails() async throws {
            let tipJar = TipJar()
            await tipJar.load()
            let tip = try #require(tipJar.tips.first)
            await tipJar.buy(tip) { _ in throw StoreKitError.unknown }
            #expect(tipJar.status == .failed)
        }
    }
#endif
