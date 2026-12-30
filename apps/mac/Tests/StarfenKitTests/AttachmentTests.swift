import CoreGraphics
import Foundation
import ImageIO
import Testing
import StarfenDemo
import StarfenKit
import UniformTypeIdentifiers

/// Pictures and files that go with a message.
@Suite struct AttachmentTests {
    let demo: DemoWorld
    let photo: String
    let sheet: String
    let words: String

    init() throws {
        demo = try DemoWorld.load()
        photo = demo.scenario["files.photo"]
        sheet = demo.scenario["files.sheet"]
        words = demo.addHotels
    }

    /// A picture of one color, written as a file of some kind.
    private func picture(_ width: Int, _ height: Int, as type: UTType = .png) throws -> Data {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let target = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(target, image, nil)
        #expect(CGImageDestinationFinalize(target))
        return data as Data
    }

    private func size(of data: Data) throws -> (width: Int, height: Int, kind: String) {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let about = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        return (about[kCGImagePropertyPixelWidth] as? Int ?? 0, about[kCGImagePropertyPixelHeight] as? Int ?? 0, (CGImageSourceGetType(source) as String?) ?? "")
    }

    @Test func aMessageNamesWhatGoesWithItBeforeItsWords() {
        let files = [
            Attachment(id: "a", file: "file-1", name: photo, isPicture: true),
            Attachment(id: "b", file: "file-2", name: sheet, isPicture: false),
        ]
        let expected: JSON = [[
            "type": "message", "role": "user",
            "content": [
                ["type": "input_image", "file_id": "file-1"],
                ["type": "input_file", "file_id": "file-2", "filename": .string(sheet)],
                ["type": "input_text", "text": .string(words)],
            ],
        ]]
        #expect(Attachment.message(words, with: files) == expected)
        // Without words there is no part of text, and without files the words go as they are.
        #expect(Attachment.message("", with: [files[1]])[0]["content"].array.count == 1)
        #expect(Attachment.message(words, with: []) == .string(words))
    }

    @Test func whatTheServerDoesNotHaveYetIsNotNamed() {
        let onItsWay = Attachment(id: "a", name: photo, isPicture: true, state: .giving)
        #expect(onItsWay.part == nil)
        #expect(Attachment.message(words, with: [onItsWay]) == .string(words))
    }

    @Test func whatCameWithAMessageIsReadBack() {
        let message: JSON = [
            "id": "msg_1", "type": "message", "role": "user",
            "content": [
                ["type": "input_image", "file_id": "file-1"],
                ["type": "input_file", "file_id": "file-2", "filename": .string(sheet)],
                ["type": "input_text", "text": .string(words)],
            ],
        ]
        #expect(Attachment.given(with: message) == [
            Attachment(id: "msg_1.0", file: "file-1", name: "Picture", isPicture: true),
            Attachment(id: "msg_1.1", file: "file-2", name: sheet, isPicture: false),
        ])
        #expect(Live.written(message) == words)
        // To the Personal Agent too. A message of nothing but a file is still something that was said.
        let said = Live.thread([message, ["id": "msg_2", "type": "message", "role": "user", "content": [["type": "input_file", "file_id": "file-3", "filename": .string(sheet)]]]], in: demo.world(at: .approval))
        #expect(said.map(\.kind) == [.user(words), .user("")])
        #expect(said[0].files.map(\.file) == ["file-1", "file-2"] && said[1].files.map(\.name) == [sheet])
        #expect(Attachment.given(with: ["id": "msg_3", "content": .string(words)]).isEmpty)
    }

    @Test(arguments: [("Sea 09.10.png", true), ("beach.jpg", true), ("IMG_0042.HEIC", true), ("map.svg", false), ("tickets.pdf", false), ("Hotels.xlsx", false), ("png", false)])
    func aPictureIsWhatAnAgentCanLookAt(name: String, isPicture: Bool) {
        #expect(Attachment.isPicture(name) == isPicture)
    }

    @Test func aPictureWithoutANameIsCalledAfterTheTime() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let morning = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 9, minute: 5)))
        #expect(Attachment.pastedName(at: morning, calendar: calendar) == "Picture 09.05.png")
        #expect(Attachment.pastedName(at: morning, ending: "jpg", calendar: calendar) == "Picture 09.05.jpg")
        #expect(Attachment.names([]) == "")
        let files = [Attachment(id: "a", name: photo, isPicture: true), Attachment(id: "b", name: sheet, isPicture: false), Attachment(id: "c", name: sheet, isPicture: false)]
        #expect(Attachment.names([files[0]]) == photo && Attachment.names(files) == "\(photo) and 2 more")
    }

    @Test func aLargePictureIsMadeSmallerAndASmallOneIsLeftAlone() throws {
        let small = try picture(400, 300)
        let same = Pictures.fitted(small, name: photo)
        #expect(same.data == small && same.name == photo)
        // A large screenshot stays a PNG, with its longer side at the most that is of use.
        let large = Pictures.fitted(try picture(3000, 1200), name: photo)
        let now = try size(of: large.data)
        #expect(now.width == Pictures.most && now.height == 800 && now.kind == "public.png" && large.name == photo)
        // A photo of a kind that agents don't take becomes a JPEG, and is named so.
        let photoOfAnotherKind = Pictures.fitted(try picture(800, 600, as: .tiff), name: "sea.tiff")
        #expect(try size(of: photoOfAnotherKind.data).kind == "public.jpeg" && photoOfAnotherKind.name == "sea.jpg")
    }

    @Test func whatIsNoPictureComesBackAsItIs() {
        let text = Data(words.utf8)
        let same = Pictures.fitted(text, name: sheet)
        #expect(same.data == text && same.name == sheet)
        #expect(Pictures.small(text, most: 100) == nil)
    }

    @Test func aSmallCopyFitsWhatItIsShownIn() throws {
        let small = try #require(Pictures.small(try picture(1200, 600), most: 300))
        #expect(small.width == 300 && small.height == 150)
    }

    @Test func whatTheUserSaysToAPieceOfWorkCarriesItsFiles() throws {
        var world = demo.world(at: .approval)
        let work = try #require(world.works.first)
        let file = Attachment(id: "a", file: "file-1", name: sheet, isPicture: false)
        world.say(words, to: work.id, id: "said_1", files: [file])
        #expect(world.work(work.id)?.items.last?.files == [file])
        // One with no words is called by what came with it, where the user can go back to before it.
        world.say("", to: work.id, id: "said_2", files: [file])
        #expect(world.work(work.id)?.checkpoints.last?.title == "before “\(sheet)”")
    }
}
