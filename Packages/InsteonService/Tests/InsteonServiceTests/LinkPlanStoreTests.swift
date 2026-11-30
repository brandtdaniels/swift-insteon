import Foundation
import InsteonProtocol
import Testing
@testable import InsteonService

/// The plans the service keeps in memory: five minutes, at most eight, and why a closed one is closed.
@Suite(.timeLimit(.minutes(1)))
struct LinkPlanStoreTests {
  let start = Date(timeIntervalSince1970: 1_800_000_000)
  let device = InsteonAddress(0x1A, 0x2B, 0x3C)

  private func plan(_ number: Int) -> LinkPlan {
    LinkPlan(change: LinkChange(action: .add, device: device, method: .database), id: "sha256:" + String(repeating: String(number % 10), count: 64), steps: [], devices: [], warnings: [], refusals: [], linksInPlace: [], orphans: [])
  }

  @Test func keepsAPlanUntilItsExpiryAndThenSaysItExpired() {
    var store = LinkPlanStore()
    let kept = plan(1)

    store.keep(kept, expiresAt: start.addingTimeInterval(300), now: start)

    #expect(store.open(kept.id!, now: start.addingTimeInterval(299)) == kept)
    #expect(store.open(kept.id!, now: start.addingTimeInterval(300)) == nil)
    #expect(store.closure(of: kept.id!) == .expired)
  }

  @Test func keepsAtMostEightPlansAndTheOldestIsClosedAsExpired() {
    var store = LinkPlanStore()
    let plans = (0..<9).map(plan)

    for kept in plans { store.keep(kept, expiresAt: start.addingTimeInterval(300), now: start) }

    #expect(store.open(plans[0].id!, now: start) == nil)
    #expect(store.closure(of: plans[0].id!) == .expired)
    #expect(store.open(plans[1].id!, now: start) == plans[1])
    #expect(store.open(plans[8].id!, now: start) == plans[8])
  }

  @Test func closingAPlanForgetsItOpenAndRemembersWhy() {
    var store = LinkPlanStore()
    let kept = plan(2)
    store.keep(kept, expiresAt: start.addingTimeInterval(300), now: start)

    store.close(kept.id!, as: .notApplicable)

    #expect(store.open(kept.id!, now: start) == nil)
    #expect(store.closure(of: kept.id!) == .notApplicable)
    #expect(store.closure(of: "sha256:" + String(repeating: "f", count: 64)) == nil)
  }

  @Test func plansTheSameAgainTakesItsPlaceWithItsNewExpiryAndIsOpenAgain() {
    var store = LinkPlanStore()
    let kept = plan(3)
    store.keep(kept, expiresAt: start.addingTimeInterval(300), now: start)
    store.close(kept.id!, as: .notApplicable)

    store.keep(kept, expiresAt: start.addingTimeInterval(500), now: start.addingTimeInterval(200))

    #expect(store.open(kept.id!, now: start.addingTimeInterval(400)) == kept)
    #expect(store.closure(of: kept.id!) == nil)
  }

  @Test func remembersAtMostSixtyFourClosedPlans() {
    var store = LinkPlanStore()
    // Distinct identifiers: sixty-five hexadecimal pairs.
    let ids = (0..<65).map { "sha256:" + String(format: "%064x", $0) }

    for id in ids { store.close(id, as: .expired) }

    #expect(store.closure(of: ids[0]) == nil)
    #expect(store.closure(of: ids[1]) == .expired)
    #expect(store.closure(of: ids[64]) == .expired)
  }
}
