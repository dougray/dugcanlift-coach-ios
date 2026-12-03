import XCTest
import ImageIO
import LiftCore
@testable import Coach

/// "Import from a photo" (ReciMe plan 1, Task 7): the box and the note.
final class PhotoImportTests: XCTestCase {

    func testCancellingThePickerChangesNothing() {
        var photo = PhotoImport()
        photo.picked(count: 0)
        XCTAssertEqual(photo.phase, .idle)
        XCTAssertNil(photo.boxText)
        XCTAssertNil(photo.note)
    }

    func testOnlyAllEmptyIsAFailure() {
        var photo = PhotoImport()
        photo.picked(count: 2)
        photo.finished(text: " \n ")
        XCTAssertEqual(photo.phase, .nothingRead)
        XCTAssertNil(photo.boxText)
        XCTAssertEqual(photo.note, "Couldn't read any text in that photo. Try a clearer or closer one.")
        // The join leaves out a picture with no text: a food photo beside its
        // caption reads as the caption.
        XCTAssertEqual(PhotoRecipeText.join([[[" "]], [["Serves 4"]]]), "Serves 4")
    }

    func testTextReplacesTheBox() {
        var photo = PhotoImport()
        photo.picked(count: 1)
        XCTAssertEqual(photo.note, "Reading the photo\u{2026}")
        photo.finished(text: "2 eggs")
        XCTAssertEqual(photo.boxText, "2 eggs")
        XCTAssertEqual(photo.note, "Check the numbers. A photo can misread them.")
    }

    func testNoSecondPickWhileReading() {
        var photo = PhotoImport()
        photo.picked(count: 1)
        XCTAssertFalse(photo.canPick)
        photo.picked(count: 3)
        XCTAssertEqual(photo.phase, .reading)
        photo.finished(text: "x")
        XCTAssertTrue(photo.canPick)
    }

    func testTheTitleIsTheApprovedOne() {
        XCTAssertEqual(PhotoImport.title, "Import from a photo")
    }

    func testASidewaysPhotoKeepsItsOrientationForVision() throws {
        // A 3 x 2 JPEG written with EXIF orientation 6 (rotated right).
        let data = NSMutableData()
        let image = try XCTUnwrap(CGContext(data: nil, width: 3, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage())
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        let decoded = try XCTUnwrap(RecipePasteImportView.image(from: data as Data))
        XCTAssertEqual(decoded.1, .right)
        XCTAssertEqual(decoded.0.width, 3, "decoded as stored; Vision applies the orientation")
    }
}
