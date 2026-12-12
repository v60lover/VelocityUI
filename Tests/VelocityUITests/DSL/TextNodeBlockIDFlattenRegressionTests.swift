// TextNodeBlockIDFlattenRegressionTests.swift

import XCTest
@_spi(Diagnostics) @testable import VelocityUI

@MainActor
final class TextNodeBlockIDFlattenRegressionTests: XCTestCase {

    func testFlattenPreservesIntrinsicTextNodeBlockID() {
        let expectedID = BlockID("streaming-paragraph")
        let table = flatten(
            VStackNode {
                TextNode("Hello", blockID: expectedID)
            },
            itemID: 7
        )

        XCTAssertEqual(table.blockID(at: 1), expectedID,
            "the parser-owned TextNode identity must survive the DSL-to-NodeTable boundary")
    }
}
