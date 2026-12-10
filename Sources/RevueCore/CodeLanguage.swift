import Foundation

/// Maps a file path to the highlight.js language used to color it.
public enum CodeLanguage {
    /// Files above this many UTF-16 units are shown without colors; highlighting them takes too long.
    public static let highlightLimit = 300_000

    private static let byExtension: [String: String] = [
        "swift": "swift", "js": "javascript", "mjs": "javascript", "cjs": "javascript", "jsx": "javascript",
        "ts": "typescript", "tsx": "typescript", "cs": "csharp", "json": "json", "yml": "yaml", "yaml": "yaml",
        "xml": "xml", "csproj": "xml", "props": "xml", "targets": "xml", "plist": "xml", "svg": "xml", "xaml": "xml",
        "config": "xml", "html": "xml", "htm": "xml", "cshtml": "xml", "razor": "xml", "vue": "xml",
        "css": "css", "scss": "scss", "less": "less", "md": "markdown", "markdown": "markdown",
        "py": "python", "rb": "ruby", "go": "go", "rs": "rust", "java": "java", "kt": "kotlin", "kts": "kotlin",
        "php": "php", "sh": "bash", "bash": "bash", "zsh": "bash", "ps1": "powershell", "sql": "sql",
        "c": "c", "h": "c", "cpp": "cpp", "cc": "cpp", "hpp": "cpp", "m": "objectivec", "mm": "objectivec",
        "toml": "ini", "ini": "ini", "cfg": "ini", "conf": "ini", "editorconfig": "ini", "gradle": "gradle",
        "lua": "lua", "r": "r", "dart": "dart", "graphql": "graphql", "proto": "protobuf", "diff": "diff",
        "patch": "diff", "twig": "twig", "groovy": "groovy", "tf": "ini", "dockerfile": "dockerfile"
    ]

    private static let byFileName: [String: String] = [
        "dockerfile": "dockerfile", "makefile": "makefile", "gemfile": "ruby", "rakefile": "ruby", "jenkinsfile": "groovy"
    ]

    /// Nil when the file type is unknown; such files are shown as plain text.
    public static func name(forPath path: String) -> String? {
        let fileName = (path as NSString).lastPathComponent.lowercased()
        if let language = byFileName[fileName] { return language }
        let pathExtension = (fileName as NSString).pathExtension
        // A dotfile such as ".editorconfig" has no extension, only a name.
        let key = pathExtension.isEmpty && fileName.hasPrefix(".") ? String(fileName.dropFirst()) : pathExtension
        return byExtension[key]
    }
}
