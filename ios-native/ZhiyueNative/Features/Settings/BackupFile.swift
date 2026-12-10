//
//  BackupFile.swift
//  智阅题库 · 设置 · 备份导出
//

import SwiftUI
import UniformTypeIdentifiers

/// 备份导出用的文件封装：点「导出」时才把整库编码成文本。
struct BackupFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    var text: String

    init(text: String = "{}") {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        if let d = configuration.file.regularFileContents {
            text = String(decoding: d, as: UTF8.self)
        } else {
            text = "{}"
        }
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
