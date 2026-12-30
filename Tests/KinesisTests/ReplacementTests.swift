import Foundation
import Testing
@testable import Kinesis
import KinesisCore

@Test func replacementRequiresOneMatchingAdvertisementWithChangedID() {
    let old = BandDevice(address: UUID().uuidString, name: "Meta Band 1234")
    let new = BandDevice(address: UUID().uuidString, name: "meta band 1234")
    let other = BandDevice(address: UUID().uuidString, name: "Meta Band 5678")
    let duplicate = BandDevice(address: UUID().uuidString, name: old.name)
    #expect(BandModel.replacement(for: old, among: [other, new]) == new)
    for input in [[], [old], [other], [new, duplicate], [old,new], [BandDevice(address: "invalid", name: old.name)]] {
        #expect(BandModel.replacement(for: old, among: input) == nil)
    }
}
