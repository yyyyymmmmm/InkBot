// [device-access] Photos for Device Access: the pure plan/formatting rules (HermesKit/Device/DeviceAccess+Photos.swift),
// and one-time image sharing with a synthetic source instead of the user's library.

import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers
import Testing
@testable import InkBot

@MainActor struct DeviceAccessPhotosTests {
    private let id = String(repeating: "a", count: 32)

    private func request(_ args: [String: JSONValue] = [:], op: String = "photos.search") -> DeviceAccess.Request {
        DeviceAccess.Request(id: id, op: op, args: args)
    }

    @Test func searchPlanDefaultsAndClampsItsLimit() {
        let plan = DeviceAccess.photoSearchPlan(request())
        #expect(plan.media == .any && plan.limit == 25 && plan.near == nil && plan.start == nil && plan.favorites == nil)
        let big = DeviceAccess.photoSearchPlan(request(["limit": 500, "media": "screenshot"]))
        #expect(big.limit == 50 && big.media == .screenshot)
        let zero = DeviceAccess.photoSearchPlan(request(["limit": 0]))
        #expect(zero.limit == 1)
        let bad = DeviceAccess.photoSearchPlan(request(["media": "nonsense"]))
        #expect(bad.media == .any)
    }

    @Test func nearDefaultsAndClampsItsRadius() {
        let plan = DeviceAccess.photoSearchPlan(request(["near": ["latitude": 10, "longitude": 20, "radius_km": 500]]))
        #expect(plan.near?.latitude == 10 && plan.near?.radiusKm == 50)
        let defaulted = DeviceAccess.photoSearchPlan(request(["near": ["latitude": 10, "longitude": 20]]))
        #expect(defaulted.near?.radiusKm == 1)
        #expect(DeviceAccess.photoSearchPlan(request(["near": ["latitude": 10]])).near == nil, "longitude missing: no near at all")
    }

    @Test func getPlanNeedsAnIdAndClampsMaxPixels() throws {
        #expect(DeviceAccess.photoGetPlan(request(op: "photos.get")) == nil)
        let plan = try #require(DeviceAccess.photoGetPlan(request(["id": "X", "max_pixels": 9000], op: "photos.get")))
        #expect(plan.id == "X" && plan.maxPixels == 2048)
        let defaulted = try #require(DeviceAccess.photoGetPlan(request(["id": "X"], op: "photos.get")))
        #expect(defaulted.maxPixels == 1600)
    }

    @Test func distanceIsZeroAtTheSamePointAndAboutRightForADegree() {
        #expect(DeviceAccess.kmBetween(0, 0, 0, 0) == 0)
        let oneDegree = DeviceAccess.kmBetween(0, 0, 1, 0)
        #expect(oneDegree > 110 && oneDegree < 112, "a degree of latitude is about 111 km")
    }

    @Test func fittedSizeKeepsProportionsAndNeverUpscales() {
        let shrunk = DeviceAccess.fittedPixelSize(width: 4000, height: 2000, longestSide: 2000)
        #expect(shrunk.width == 2000 && shrunk.height == 1000)
        let kept = DeviceAccess.fittedPixelSize(width: 400, height: 200, longestSide: 2000)
        #expect(kept.width == 400 && kept.height == 200, "never upscales")
    }

    @Test func photoKindPicksScreenshotOverLiveOverVideo() {
        #expect(DeviceAccess.photoKind(isScreenshot: true, isLive: true, isVideo: true) == "screenshot")
        #expect(DeviceAccess.photoKind(isScreenshot: false, isLive: true, isVideo: false) == "live")
        #expect(DeviceAccess.photoKind(isScreenshot: false, isLive: false, isVideo: true) == "video")
        #expect(DeviceAccess.photoKind(isScreenshot: false, isLive: false, isVideo: false) == "photo")
    }

    @Test func searchNeverSendsPlace() {
        let summary = DeviceAccess.PhotoSummary(id: "X", date: nil, kind: "photo", width: 10, height: 20, durationS: nil,
                                                favorite: true, place: (37.33332, -122.03123))
        let wire = PhotosLookup.searchResult(summary)
        #expect(wire["id"]?.string == "X" && wire["favorite"]?.bool == true && wire["date"] == nil && wire["duration_s"] == nil)
        #expect(wire["place"] == nil && wire["latitude"] == nil && wire["longitude"] == nil)
    }

    @Test func fileNameIsTheDay() throws {
        let date = try #require(DeviceAccess.date("2026-11-01"))
        #expect(DeviceAccess.photoFileName(date.date) == "photo-2026-11-01.jpg")
    }

    @Test func searchAndSendNeverGrantEachOther() async {
        let search = await PhotosAccess.answer(request(), scopes: ["send"])
        let send = await PhotosAccess.answer(request(["id": "X"], op: "photos.get"), scopes: ["find"])
        #expect(search.status == .unavailable && search.result.isEmpty)
        #expect(send.status == .unavailable && send.file == nil)
        #expect(await PhotosAccess.requestPermission(turningOn: "send"))
    }

    @Test func selectionSendsOnlyResizedPixels() throws {
        let source = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(source as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil))
        let image = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 80)).image { _ in }
        let metadata: [CFString: Any] = [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 10.0, kCGImagePropertyGPSLatitudeRef: "N"],
                                        kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFArtist: "fixture"]]
        CGImageDestinationAddImage(dest, try #require(image.cgImage), metadata as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
        let input = try #require(CGImageSourceCreateWithData(source as CFData, nil))
        let original = try #require(CGImageSourceCopyPropertiesAtIndex(input, 0, nil) as? [CFString: Any])
        #expect(original[kCGImagePropertyGPSDictionary] != nil)
        let answer = PhotosLookup.selectedImage(input, maxPixels: 64)
        let file = try #require(answer.file)
        #expect(answer.status == .done && answer.result.isEmpty)
        #expect(file.type == "image/jpeg" && file.name == "photo.jpg" && file.data.count < 3 * 1024 * 1024)
        let output = try #require(CGImageSourceCreateWithData(file.data as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(output, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyPixelWidth] as? Int == 64)
        #expect(properties[kCGImagePropertyGPSDictionary] == nil)
        #expect((properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFArtist] == nil)
    }
}
