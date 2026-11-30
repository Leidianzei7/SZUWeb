// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "SZUWeb",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "SZUWeb", targets: ["SZUWeb"]),
    ],
    targets: [
        // 协议与平台无关的核心：SRun / ePortal 认证、连通性探测、钥匙串、配置与日志。
        .target(name: "SZUWebCore", resources: [.copy("Resources/PortalMessages.json")]),
        // 应用本体：菜单栏 + 主窗口 + 命令行入口（同一个可执行文件）。
        .executableTarget(name: "SZUWeb", dependencies: ["SZUWebCore"]),
        .testTarget(name: "SZUWebCoreTests", dependencies: ["SZUWebCore"], resources: [.copy("Fixtures/srun-vectors.json")]),
    ]
)
