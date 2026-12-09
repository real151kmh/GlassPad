import XCTest
@testable import GlassPad

final class CategoryMappingTests: XCTestCase {
    func testStandardAppleCategoryMappings() {
        XCTAssertEqual(BuiltInCategory.from(lsApplicationCategoryType: "public.app-category.productivity"), .productivity)
        XCTAssertEqual(BuiltInCategory.from(lsApplicationCategoryType: "public.app-category.business"), .productivity)
        XCTAssertEqual(BuiltInCategory.from(lsApplicationCategoryType: "public.app-category.developer-tools"), .developerTools)
        XCTAssertEqual(BuiltInCategory.from(lsApplicationCategoryType: "public.app-category.graphics-design"), .graphicsAndDesign)
        XCTAssertEqual(BuiltInCategory.from(lsApplicationCategoryType: "public.app-category.photography"), .graphicsAndDesign)
        XCTAssertEqual(BuiltInCategory.from(lsApplicationCategoryType: "public.app-category.utilities"), .utilities)
        XCTAssertEqual(BuiltInCategory.from(lsApplicationCategoryType: "public.app-category.social-networking"), .social)
        XCTAssertEqual(BuiltInCategory.from(lsApplicationCategoryType: "public.app-category.music"), .mediaAndMusic)
        XCTAssertEqual(BuiltInCategory.from(lsApplicationCategoryType: "public.app-category.video"), .mediaAndMusic)
        XCTAssertEqual(BuiltInCategory.from(lsApplicationCategoryType: "public.app-category.education"), .education)
        XCTAssertEqual(BuiltInCategory.from(lsApplicationCategoryType: "public.app-category.finance"), .finance)
        XCTAssertEqual(BuiltInCategory.from(lsApplicationCategoryType: "public.app-category.games"), .games)
        XCTAssertEqual(BuiltInCategory.from(lsApplicationCategoryType: "public.app-category.action-games"), .games)
    }

    func testUnknownAndEmptyCategoriesFallbackToOther() {
        XCTAssertEqual(BuiltInCategory.from(lsApplicationCategoryType: nil), .other)
        XCTAssertEqual(BuiltInCategory.from(lsApplicationCategoryType: ""), .other)
        XCTAssertEqual(BuiltInCategory.from(lsApplicationCategoryType: "   "), .other)
        XCTAssertEqual(BuiltInCategory.from(lsApplicationCategoryType: "public.app-category.unknown"), .other)
    }
}
