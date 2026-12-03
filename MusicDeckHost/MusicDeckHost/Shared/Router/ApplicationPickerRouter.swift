import AppKit
import UniformTypeIdentifiers

@MainActor
protocol ApplicationPicking {
    func chooseApplication(title: String, prompt: String) -> URL?
}

@MainActor
struct ApplicationPickerRouter: ApplicationPicking {
    func chooseApplication(title: String, prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.prompt = prompt
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.canCreateDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        return panel.runModal() == .OK ? panel.url : nil
    }
}
