import AppKit
#if canImport(PressureCore)
import PressureCore
#endif

/// Presents preferences while leaving persistence to their respective controllers.
public final class SoundSettingsViewController: NSViewController {
    public let language: InterfaceLanguage
    public let soundEnabled = NSButton(checkboxWithTitle:"",target:nil,action:nil)
    public let soundPack = NSPopUpButton()
    public let loadPreview = NSButton()
    public let launchPreview = NSButton()
    public let playbackStatus = NSTextField(wrappingLabelWithString:"")
    public let automaticUpdateChecks = NSButton(checkboxWithTitle:"",target:nil,action:nil)
    public let checkForUpdates = NSButton()
    public var onSoundChanged: ((Bool, SoundPack) -> Void)?
    public var onSoundPreview: ((SoundEvent) -> Bool)?
    public var onAutomaticUpdatesChanged: ((Bool) -> Void)?
    public var onCheckForUpdates: (() -> Void)?
    private let updates = NSStackView()

    public init(language: InterfaceLanguage = InterfaceLanguage()) {
        self.language = language
        super.init(nibName:nil,bundle:nil)
    }
    required init?(coder:NSCoder) { fatalError("Use init(language:)") }
    private func text(_ en:String,_ ru:String) -> String { language.text(en,ru) }

    public override func loadView() {
        view = NSView(frame:NSRect(x:0,y:0,width:480,height:330))
        let heading = NSTextField(labelWithString:text("Sounds", "Звуки"))
        heading.font = .systemFont(ofSize:20,weight:.semibold)
        let explanation = NSTextField(wrappingLabelWithString:text(
            "Sound effects for sustained high load and applications opened while load is high.",
            "Сигналы при устойчивой высокой нагрузке и запуске приложений во время неё."))
        explanation.textColor = .secondaryLabelColor
        explanation.font = .systemFont(ofSize:13)
        soundEnabled.title = text("Play sound effects", "Воспроизводить звуки")
        soundEnabled.target = self; soundEnabled.action = #selector(soundChanged)
        soundPack.addItems(withTitles:[text("Calm", "Спокойный"),text("Comic", "Комичный")])
        soundPack.target = self; soundPack.action = #selector(soundChanged)
        soundPack.setAccessibilityLabel(text("Sound pack", "Звуковой пакет"))
        let packLabel = NSTextField(labelWithString:text("Sound pack:", "Звуковой пакет:"))
        let packRow = NSStackView(views:[packLabel,soundPack])
        packRow.spacing = 12
        soundPack.widthAnchor.constraint(equalToConstant:200).isActive = true
        for (button,title,action) in [
            (loadPreview,text("High Load", "Высокая нагрузка"),#selector(previewLoad)),
            (launchPreview,text("App Launch", "Запуск приложения"),#selector(previewLaunch))
        ] {
            button.title = title; button.target = self; button.action = action
            button.bezelStyle = .rounded
            button.image = NSImage(systemSymbolName:"play.fill",accessibilityDescription:nil)
            button.imagePosition = .imageLeading
            button.setAccessibilityLabel(text("Preview: ", "Прослушать: ") + title)
        }
        let previews = NSStackView(views:[loadPreview,launchPreview]); previews.spacing = 8
        let previewLabel = NSTextField(labelWithString:text("Preview", "Прослушать"))
        previewLabel.font = .systemFont(ofSize:13,weight:.semibold)
        let note = NSTextField(wrappingLabelWithString:text(
            "Changes are saved automatically. Changing the pack is silent. Previews do not affect automatic alerts.",
            "Изменения сохраняются сразу. Смена пакета не воспроизводит звук. Прослушивание не влияет на автоматические сигналы."))
        note.font = .systemFont(ofSize:11); note.textColor = .secondaryLabelColor
        playbackStatus.font = .systemFont(ofSize:12)
        playbackStatus.isHidden = true
        let updatesHeading = NSTextField(labelWithString:text("Updates", "Обновления"))
        updatesHeading.font = heading.font
        automaticUpdateChecks.title = text("Automatically check for updates", "Проверять обновления автоматически")
        automaticUpdateChecks.target = self; automaticUpdateChecks.action = #selector(updateChecksChanged)
        checkForUpdates.title = text("Check for Updates…", "Проверить обновления…")
        checkForUpdates.bezelStyle = .rounded
        checkForUpdates.target = self; checkForUpdates.action = #selector(checkNow)
        [updatesHeading, automaticUpdateChecks, checkForUpdates].forEach(updates.addArrangedSubview)
        updates.orientation = .vertical; updates.alignment = .leading; updates.spacing = 8
        updates.isHidden = true
        let stack = NSStackView(views:[heading,explanation,soundEnabled,packRow,previewLabel,previews,note,playbackStatus,updates])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
        stack.setCustomSpacing(20,after:explanation)
        stack.setCustomSpacing(20,after:packRow)
        stack.setCustomSpacing(6,after:previewLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo:view.leadingAnchor,constant:24),
            stack.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-24),
            stack.topAnchor.constraint(equalTo:view.topAnchor,constant:24),
            stack.bottomAnchor.constraint(lessThanOrEqualTo:view.bottomAnchor,constant:-24)
        ])
        for field in [explanation,note,playbackStatus] {
            field.widthAnchor.constraint(equalTo:stack.widthAnchor).isActive = true
        }
        preferredContentSize = NSSize(width:480,height:360)
        configureSound(muted:false,pack:.calm)
    }
    public func configureUpdates(automatically:Bool?) {
        loadViewIfNeeded()
        updates.isHidden = automatically == nil
        automaticUpdateChecks.state = automatically == true ? .on : .off
        preferredContentSize = NSSize(width:480,height:automatically == nil ? 360 : 470)
    }
    @objc private func updateChecksChanged() {
        onAutomaticUpdatesChanged?(automaticUpdateChecks.state == .on)
    }
    @objc private func checkNow() { onCheckForUpdates?() }
    public func configureSound(muted:Bool,pack:SoundPack) {
        loadViewIfNeeded()
        soundEnabled.state = muted ? .off : .on
        soundPack.selectItem(at:pack == .calm ? 0 : 1)
        loadPreview.isEnabled = !muted; launchPreview.isEnabled = !muted
        playbackStatus.stringValue = ""; playbackStatus.isHidden = true
    }
    @objc private func soundChanged() {
        let muted = soundEnabled.state != .on
        loadPreview.isEnabled = !muted; launchPreview.isEnabled = !muted
        playbackStatus.stringValue = ""; playbackStatus.isHidden = true
        onSoundChanged?(muted,soundPack.indexOfSelectedItem == 0 ? .calm : .comic)
    }
    @objc private func previewLoad() { preview(.load) }
    @objc private func previewLaunch() { preview(.launch) }
    private func preview(_ event:SoundEvent) {
        guard soundEnabled.state == .on else { return }
        let succeeded = onSoundPreview?(event) == true
        playbackStatus.stringValue = succeeded ? "" : text(
            "Could not play the sound. Try again or choose another sound pack.",
            "Не удалось воспроизвести звук. Повторите попытку или выберите другой пакет.")
        playbackStatus.isHidden = succeeded
        if !succeeded, let window = view.window {
            NSAccessibility.post(element:window,notification:.announcementRequested,userInfo:[
                .announcement:playbackStatus.stringValue,.priority:NSAccessibilityPriorityLevel.medium.rawValue
            ])
        }
    }
}

public final class SettingsWindow: NSWindowController {
    public let settings: SoundSettingsViewController
    public init(language:InterfaceLanguage = InterfaceLanguage()) {
        settings = SoundSettingsViewController(language:language)
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:480,height:360),
                              styleMask:[.titled,.closable],backing:.buffered,defer:false)
        window.title = language.text("Pressure Settings", "Настройки Pressure")
        window.isReleasedWhenClosed = false
        window.contentViewController = settings
        super.init(window:window)
        window.center()
    }
    required init?(coder:NSCoder) { fatalError("Use init(language:)") }
    public func show(muted:Bool,pack:SoundPack) {
        settings.configureSound(muted:muted,pack:pack)
        window?.setContentSize(settings.preferredContentSize)
        showWindow(nil)
        NSApp.activate(ignoringOtherApps:true)
    }
}
