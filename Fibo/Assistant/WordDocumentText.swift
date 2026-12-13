import Compression
import Foundation

/// Text-only Word import. No macros, field evaluation, external relationships or network access.
enum WordDocumentText {
  static let maximumXMLBytes = 8 * 1024 * 1024

  static func docx(_ data: Data) throws -> String {
    let bytes = CheckedBytes(data)
    // Locate the ZIP end record, including archives with a comment.
    guard bytes.count >= 22 else { throw AssistantError.unsupported }
    var end: Int?
    for i in stride(from: bytes.count - 22, through: max(0, bytes.count - 65_557), by: -1) {
      if try bytes.u32(i) == 0x0605_4b50,
        i + 22 + Int(try bytes.u16(i + 20)) == bytes.count
      {
        end = i
        break
      }
    }
    guard let end, try bytes.u16(end + 4) == 0, try bytes.u16(end + 6) == 0 else {
      throw AssistantError.unsupported
    }
    let count = Int(try bytes.u16(end + 10))
    guard count < 10_000, count == Int(try bytes.u16(end + 8)) else {
      throw AssistantError.tooLarge
    }
    var cursor = Int(try bytes.u32(end + 16))
    let directoryEnd = cursor + Int(try bytes.u32(end + 12))
    guard directoryEnd <= end else { throw AssistantError.unsupported }
    for _ in 0..<count {
      guard cursor + 46 <= directoryEnd, try bytes.u32(cursor) == 0x0201_4b50 else {
        throw AssistantError.unsupported
      }
      let nameSize = Int(try bytes.u16(cursor + 28))
      let next =
        cursor + 46 + nameSize + Int(try bytes.u16(cursor + 30)) + Int(try bytes.u16(cursor + 32))
      guard next <= directoryEnd else { throw AssistantError.unsupported }
      let name = String(data: try bytes.data(cursor + 46, nameSize), encoding: .utf8)
      if name == "word/document.xml" {
        guard try bytes.u16(cursor + 8) & 1 == 0 else { throw AssistantError.unsupported }
        let method = try bytes.u16(cursor + 10)
        let compressedSize = Int(try bytes.u32(cursor + 20))
                guard compressedSize > 0 else { throw AssistantError.unsupported }
        let size = Int(try bytes.u32(cursor + 24))
        guard size > 0, size <= maximumXMLBytes else { throw AssistantError.tooLarge }
        let local = Int(try bytes.u32(cursor + 42))
        guard try bytes.u32(local) == 0x0403_4b50 else { throw AssistantError.unsupported }
        let offset = local + 30 + Int(try bytes.u16(local + 26)) + Int(try bytes.u16(local + 28))
        let payload = try bytes.data(offset, compressedSize)
        let xml: Data
        if method == 0 {
          xml = payload
        } else if method == 8 {
          var output = Data(count: size + 1)
          let capacity = output.count
          let decoded = output.withUnsafeMutableBytes { target in
            payload.withUnsafeBytes { source in
              compression_decode_buffer(
                target.bindMemory(to: UInt8.self).baseAddress!, capacity,
                source.bindMemory(to: UInt8.self).baseAddress!, payload.count, nil, COMPRESSION_ZLIB
              )
            }
          }
          guard decoded == size else { throw AssistantError.unsupported }
          output.count = size
          xml = output
        } else {
          throw AssistantError.unsupported
        }
        guard xml.count == size, crc32(xml) == (try bytes.u32(cursor + 16)) else {
          throw AssistantError.unsupported
        }
        return try readXML(xml)
      }
      cursor = next
    }
    throw AssistantError.unsupported
  }

  private static func crc32(_ data: Data) -> UInt32 {
    var crc: UInt32 = 0xffff_ffff
    for byte in data {
      crc ^= UInt32(byte)
      for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 == 0 ? 0 : 0xedb8_8320) }
    }
    return ~crc
  }

  private final class TextXML: NSObject, XMLParserDelegate {
    var text = ""
    var readingText = false
    func parser(
      _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
      qualifiedName: String?, attributes: [String: String]
    ) {
      guard
        namespaceURI == "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
          || namespaceURI == "http://purl.oclc.org/ooxml/wordprocessingml/main"
      else { return }
      if name == "t" { readingText = true }
      if name == "tab" { text += "\t" }
      if name == "br" || name == "cr" { text += "\n" }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
      if readingText { text += string }
    }
    func parser(
      _ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?
    ) {
      if name == "t" { readingText = false }
      if name == "p" { text += "\n" }
    }
  }
  private static func readXML(_ xml: Data) throws -> String {
    guard let string = String(data: xml, encoding: .utf8), !string.utf8.contains(0) else {
      throw AssistantError.unsupported
    }
    let source = string.uppercased()
    guard !source.contains("<!DOCTYPE"), !source.contains("<!ENTITY") else {
      throw AssistantError.unsupported
    }
    let reader = TextXML()
    let parser = XMLParser(data: xml)
    parser.shouldProcessNamespaces = true
    parser.shouldResolveExternalEntities = false
    parser.delegate = reader
    guard parser.parse() else { throw AssistantError.unsupported }
    return reader.text
  }

  /// Microsoft Word 97–2003 compound files, including compressed and UTF-16 text pieces.
  static func doc(_ data: Data) throws -> String {
    let compound = try CompoundDocument(data)
    let word = CheckedBytes(try compound.stream(named: "WordDocument"))
    guard try word.u16(0) == 0xa5ec, try word.u16(2) >= 0x00c1,
      try word.u16(10) & 0x8100 == 0
    else { throw AssistantError.unsupported }
    let tableName = try word.u16(10) & 0x0200 == 0 ? "0Table" : "1Table"
    let table = CheckedBytes(try compound.stream(named: tableName))
    let lw = 34 + Int(try word.u16(32)) * 2
    let pairs = lw + 2 + Int(try word.u16(lw)) * 4
    guard try word.u16(pairs) > 33 else { throw AssistantError.unsupported }
    let clx = Int(try word.u32(pairs + 2 + 33 * 8))
    let length = Int(try word.u32(pairs + 6 + 33 * 8))
    let clxData = CheckedBytes(try table.data(clx, length))
    var offset = 0
    while try clxData.u8(offset) == 1 { offset += 3 + Int(try clxData.u16(offset + 1)) }
    guard try clxData.u8(offset) == 2 else { throw AssistantError.unsupported }
    let plc = CheckedBytes(try clxData.data(offset + 5, Int(try clxData.u32(offset + 1))))
    guard plc.count >= 4, (plc.count - 4) % 12 == 0 else { throw AssistantError.unsupported }
    let pieces = (plc.count - 4) / 12
    let mainCount = Int(try word.u32(lw + 2 + 3 * 4))
    guard mainCount <= maximumXMLBytes else { throw AssistantError.tooLarge }
    var result = ""
    for i in 0..<pieces {
      let start = Int(try plc.u32(i * 4))
      let end = Int(try plc.u32((i + 1) * 4))
      guard end >= start else { throw AssistantError.unsupported }
      if start >= mainCount { break }
      let count = min(end, mainCount) - start
      let packed = try plc.u32((pieces + 1) * 4 + i * 8 + 2)
      let compressed = packed & 0x4000_0000 != 0
      let position = Int(packed & 0x3fff_ffff) / (compressed ? 2 : 1)
      let chunk = try word.data(position, count * (compressed ? 1 : 2))
      guard
        let text = String(data: chunk, encoding: compressed ? .windowsCP1252 : .utf16LittleEndian)
      else { throw AssistantError.unsupported }
      result += text
    }
    return result.replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(
      of: "\u{0007}", with: "\t")
  }
}

private struct CheckedBytes {
  let bytes: [UInt8]
  init(_ data: Data) { bytes = Array(data) }
  var count: Int { bytes.count }
  func data(_ offset: Int, _ length: Int) throws -> Data {
    guard offset >= 0, length >= 0, offset <= count, length <= count - offset else {
      throw AssistantError.unsupported
    }
    return Data(bytes[offset..<(offset + length)])
  }
  func u8(_ offset: Int) throws -> UInt8 {
    guard offset >= 0, offset < count else { throw AssistantError.unsupported }
    return bytes[offset]
  }
  func u16(_ offset: Int) throws -> UInt16 {
    UInt16(try u8(offset)) | UInt16(try u8(offset + 1)) << 8
  }
  func u32(_ offset: Int) throws -> UInt32 {
    UInt32(try u16(offset)) | UInt32(try u16(offset + 2)) << 16
  }
}

private struct CompoundDocument {
  struct Entry {
    let name: String
    let start: UInt32
    let size: Int
    let type: UInt8
  }
  let source: CheckedBytes
  let sectorSize: Int
  let fat: [UInt32]
  let entries: [Entry]
  let miniFAT: [UInt32]
  let miniStream: Data
  private static let end: UInt32 = 0xffff_fffe

  init(_ data: Data) throws {
    let source = CheckedBytes(data)
    guard try source.data(0, 8) == Data([0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1]),
      try source.u16(28) == 0xfffe, [9, 12].contains(try source.u16(30)),
      try source.u16(32) == 6
    else { throw AssistantError.unsupported }
    let sectorSize = 1 << Int(try source.u16(30))
    let sectors = source.count / sectorSize - 1
    guard sectors > 0 else { throw AssistantError.unsupported }
    let fatCount = Int(try source.u32(44))
    guard fatCount <= (sectors + sectorSize / 4 - 1) / (sectorSize / 4) else {
      throw AssistantError.unsupported
    }
    var fatIDs: [UInt32] = []
    for i in 0..<109 {
      let id = try source.u32(76 + i * 4)
      if id < 0xffff_fffa { fatIDs.append(id) }
    }
    var next = try source.u32(68)
    var visited = Set<UInt32>()
    let difatCount = Int(try source.u32(72))
    guard difatCount <= sectors else { throw AssistantError.unsupported }
    for _ in 0..<difatCount {
      guard next < sectors, visited.insert(next).inserted else { throw AssistantError.unsupported }
      let block = CheckedBytes(try source.data((Int(next) + 1) * sectorSize, sectorSize))
      for i in 0..<(sectorSize / 4 - 1) {
        let id = try block.u32(i * 4)
        if id < 0xffff_fffa { fatIDs.append(id) }
      }
      next = try block.u32(sectorSize - 4)
    }
    guard fatIDs.count == fatCount else { throw AssistantError.unsupported }
    var fat: [UInt32] = []
    for id in fatIDs {
      guard id < sectors else { throw AssistantError.unsupported }
      let block = CheckedBytes(try source.data((Int(id) + 1) * sectorSize, sectorSize))
      for i in stride(from: 0, to: sectorSize, by: 4) { fat.append(try block.u32(i)) }
    }
    let directory = CheckedBytes(
      try Self.chain(
        source: source, start: source.u32(48), fat: fat, blockSize: sectorSize, base: sectorSize))
    var entries: [Entry] = []
    for i in stride(from: 0, through: max(0, directory.count - 128), by: 128) {
      let type = try directory.u8(i + 66)
      guard type == 2 || type == 5 else { continue }
      let length = Int(try directory.u16(i + 64))
      guard length >= 2, length <= 64, length % 2 == 0,
        let name = String(data: try directory.data(i, length - 2), encoding: .utf16LittleEndian),
        try directory.u32(i + 124) == 0
      else { throw AssistantError.unsupported }
      let size = Int(try directory.u32(i + 120))
      guard size <= source.count else { throw AssistantError.unsupported }
      entries.append(Entry(name: name, start: try directory.u32(i + 116), size: size, type: type))
    }
    guard let root = entries.first(where: { $0.type == 5 }) else {
      throw AssistantError.unsupported
    }
    let mini = CheckedBytes(
      try Self.chain(
        source: source, start: source.u32(60), fat: fat, blockSize: sectorSize, base: sectorSize))
    var miniFAT: [UInt32] = []
    for i in stride(from: 0, to: mini.count, by: 4) { miniFAT.append(try mini.u32(i)) }
    let rootData = try Self.chain(
      source: source, start: root.start, fat: fat, blockSize: sectorSize, base: sectorSize)
    guard rootData.count >= root.size else { throw AssistantError.unsupported }
    self.source = source
    self.sectorSize = sectorSize
    self.fat = fat
    self.entries = entries
    self.miniFAT = miniFAT
    self.miniStream = rootData.prefix(root.size)
  }
  func stream(named name: String) throws -> Data {
    guard let entry = entries.first(where: { $0.name == name }) else {
      throw AssistantError.unsupported
    }
    let result =
      try entry.size < 4096
      ? Self.chain(
        source: CheckedBytes(miniStream), start: entry.start, fat: miniFAT, blockSize: 64, base: 0)
      : Self.chain(
        source: source, start: entry.start, fat: fat, blockSize: sectorSize, base: sectorSize)
    guard result.count >= entry.size else { throw AssistantError.unsupported }
    return result.prefix(entry.size)
  }
  private static func chain(
    source: CheckedBytes, start: UInt32, fat: [UInt32], blockSize: Int, base: Int
  ) throws -> Data {
    var id = start
    var seen = Set<UInt32>()
    var result = Data()
    while id != end {
      guard Int(id) < fat.count, seen.insert(id).inserted, result.count <= 25 * 1024 * 1024 else {
        throw AssistantError.unsupported
      }
      result.append(try source.data(base + Int(id) * blockSize, blockSize))
      id = fat[Int(id)]
    }
    return result
  }
}
