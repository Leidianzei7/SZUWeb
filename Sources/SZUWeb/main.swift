import AppKit

// 同一个可执行文件既是菜单栏应用也是命令行工具：
// 带已知子命令启动时走 CLI，否则启动图形界面。
let arguments = Array(CommandLine.arguments.dropFirst())
if CLI.shouldHandle(arguments) {
    exit(CLI.run(arguments))
}

SZUWebApp.main()
