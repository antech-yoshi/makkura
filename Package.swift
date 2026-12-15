// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Makkura",
    platforms: [.macOS(.v14)],
    targets: [
        // 公開されていない IOKit の関数の宣言だけを置く
        .target(name: "CPrivate"),
        .target(name: "MakkuraCore", dependencies: ["CPrivate"]),
        // GitHub の Release からの更新と、iCloud Drive での設定の同期（app-common からの写し）
        .target(name: "AppCommon"),
        // メニューバーに常駐するアプリ本体
        .executableTarget(name: "Makkura", dependencies: ["MakkuraCore", "AppCommon"]),
        // モニターごとの効き方を調べるためのコマンド
        .executableTarget(name: "makkura-probe", dependencies: ["MakkuraCore"]),
        .testTarget(name: "MakkuraCoreTests", dependencies: ["MakkuraCore"]),
    ]
)
