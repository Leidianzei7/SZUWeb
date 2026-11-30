import Darwin
import Foundation
import Testing
@testable import SZUWebCore

/// 使用临时目录与测试专用的钥匙串服务名，不碰真实的账号配置。
@Suite(.serialized)
struct CredentialStoreTests {
    let dir: URL

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("szuweb-test-\(UUID().uuidString)")
        CredentialStore.fileURL = dir.appendingPathComponent("credentials.json")
        LegacyKeychain.service = "szuweb.test.unit.legacy"
        _ = LegacyKeychain.delete()
    }

    private func mode(_ path: String) -> mode_t {
        var st = stat()
        lstat(path, &st)
        return st.st_mode & 0o777
    }

    @Test func saveLoadDelete() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(try CredentialStore.probe() == .none)

        let creds = Credentials(account: "2020000001", password: "p@ss \"引号\" 1")
        try CredentialStore.save(creds)
        #expect(try CredentialStore.load() == creds)
        #expect(mode(CredentialStore.path) == 0o600)
        #expect(mode(dir.path) == 0o700)
        #expect(try CredentialStore.probe() == .available(creds))

        try CredentialStore.save(Credentials(account: "2020000002", password: "密码"))
        #expect(try CredentialStore.load()?.account == "2020000002")
        // 没有残留临时文件
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["credentials.json"])

        try CredentialStore.delete()
        #expect(try CredentialStore.load() == nil)
    }

    @Test func tightensLoosePermissions() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try CredentialStore.save(Credentials(account: "1", password: "2"))
        chmod(CredentialStore.path, 0o644)
        #expect(try CredentialStore.load()?.account == "1")
        #expect(mode(CredentialStore.path) == 0o600)
    }

    @Test func refusesSymlink() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let target = dir.appendingPathComponent("elsewhere.json")
        try Data(#"{"account":"x","password":"y"}"#.utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: CredentialStore.fileURL, withDestinationURL: target)
        #expect(throws: CredentialError.self) { try CredentialStore.load() }
    }

    @Test func migratesReadableLegacyItem() throws {
        defer { try? FileManager.default.removeItem(at: dir); _ = LegacyKeychain.delete() }
        let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                  kSecAttrService as String: LegacyKeychain.service,
                                  kSecAttrAccount as String: "2020000009",
                                  kSecValueData as String: Data("legacy-pw".utf8)]
        #expect(SecItemAdd(add as CFDictionary, nil) == errSecSuccess)
        #expect(CredentialStore.hasLegacyKeychainItem)

        // 同一程序创建的记录可静默读取：直接迁移并删除钥匙串记录。
        #expect(try CredentialStore.probe() == .available(Credentials(account: "2020000009", password: "legacy-pw")))
        #expect(!CredentialStore.hasLegacyKeychainItem)
        #expect(try CredentialStore.load()?.password == "legacy-pw")
    }
}
