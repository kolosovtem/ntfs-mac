// NTFS для Mac - бесплатная запись на флешки и диски NTFS.
// Приложение в строке меню. Движок: ntfs-3g + fuse-t (без драйвера ядра).
// Разработано produmano.kg. Реклама: Агентство Добрых Дел, https://dobroe.agency/

import AppKit
import DiskArbitration
import ServiceManagement
import UserNotifications

let kHelper = "/Library/Application Support/ntfs-mac/ntfs-helper"
let kNTFS3G = "/Library/Application Support/ntfs-mac/bin/ntfs-3g"
let kFuseT = "/usr/local/lib/libfuse-t.dylib"
let kState = "/var/run/ntfs-mac"
let kSudoers = "/etc/sudoers.d/ntfs-mac"
let kAgencyURL = "https://dobroe.agency/"
let kThanksURL = "https://t.me/dobroeagency"
let kDevURL = "https://produmano.kg/"
let kRepoURL = "https://github.com/kolosovtem/ntfs-mac"

// MARK: - Модель тома

struct NTFSVolume {
    let bsd: String            // disk4s1
    let whole: String          // disk4
    var name: String
    var size: Int64
    var systemMount: String?   // куда подключила macOS (только чтение)
    var isInternal: Bool
}

struct ActiveMount {
    let mountPoint: String
    let pid: Int32
}

enum VolumeState {
    case readOnly, writable, busy, notMounted
}

// MARK: - Помощник (root)

struct HelperResult {
    let ok: Bool
    let code: Int
    let text: String
    let cancelled: Bool
}

enum Helper {
    static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func run(_ args: [String]) -> HelperResult {
        // 1. Без пароля, если пользователь включил это правило
        if FileManager.default.fileExists(atPath: kSudoers) {
            let r = exec("/usr/bin/sudo", ["-n", kHelper] + args)
            if r.status == 0 || r.out.hasPrefix("OK") || r.out.hasPrefix("ERR") {
                return parse(r.out, status: r.status)
            }
        }
        // 2. Обычный запрос пароля администратора
        let cmd = ([kHelper] + args).map(shellQuote).joined(separator: " ")
        let escaped = cmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escaped)\" with prompt \"NTFS для Mac просит пароль, чтобы включить запись на диск.\" with administrator privileges"
        let r = exec("/usr/bin/osascript", ["-e", script])
        if r.status != 0 {
            if r.err.contains("-128") || r.err.lowercased().contains("cancel") {
                return HelperResult(ok: false, code: -128, text: "Отменено", cancelled: true)
            }
            if r.out.hasPrefix("OK") || r.out.hasPrefix("ERR") { return parse(r.out, status: r.status) }
            return HelperResult(ok: false, code: 1, text: r.err.isEmpty ? "Не удалось выполнить команду" : r.err, cancelled: false)
        }
        return parse(r.out, status: r.status)
    }

    static func parse(_ out: String, status: Int32) -> HelperResult {
        let line = out.split(separator: "\n").last(where: { $0.hasPrefix("OK") || $0.hasPrefix("ERR") }).map(String.init) ?? out
        if line.hasPrefix("OK") {
            return HelperResult(ok: true, code: 0, text: String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces), cancelled: false)
        }
        if line.hasPrefix("ERR") {
            let rest = line.dropFirst(3).trimmingCharacters(in: .whitespaces)
            let parts = rest.split(separator: " ", maxSplits: 1).map(String.init)
            let code = Int(parts.first ?? "") ?? 1
            return HelperResult(ok: false, code: code, text: parts.count > 1 ? parts[1] : "", cancelled: false)
        }
        return HelperResult(ok: status == 0, code: Int(status), text: out, cancelled: false)
    }

    static func exec(_ path: String, _ args: [String]) -> (status: Int32, out: String, err: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let o = Pipe(), e = Pipe()
        p.standardOutput = o
        p.standardError = e
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return (1, "", error.localizedDescription) }
        let od = o.fileHandleForReading.readDataToEndOfFile()
        let ed = e.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus,
                String(data: od, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                String(data: ed, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
    }

    static var installed: Bool {
        FileManager.default.isExecutableFile(atPath: kHelper) &&
        FileManager.default.isExecutableFile(atPath: kNTFS3G) &&
        FileManager.default.fileExists(atPath: kFuseT)
    }

    /// Человеческое объяснение ошибки
    static func explain(_ r: HelperResult) -> String {
        switch r.code {
        case 14:
            return "Windows на этом диске не завершила работу до конца: спящий режим или включён «Быстрый запуск».\n\nЧтобы не повредить файлы, запись не включена. Подключите диск к компьютеру с Windows и выключите его через «Завершение работы» с зажатой клавишей Shift. Совсем надёжно: в Windows выключить «Быстрый запуск» (Панель управления → Электропитание → Действия кнопок питания).\n\nЧитать файлы с диска можно и сейчас."
        case 15:
            return "Диск не был безопасно извлечён в Windows. Подключите его к Windows, откройте и безопасно извлеките, затем повторите."
        case 16, 40:
            return "Диск сейчас занят. Закройте файлы и окна Finder с этого диска и повторите."
        case 12:
            return "На этом томе не NTFS, или он зашифрован BitLocker. Такие диски приложение не трогает."
        case 13:
            return "Файловая система диска повреждена. Проверьте его в Windows: правый клик по диску → Свойства → Сервис → Проверить. Запись не включена, чтобы не сделать хуже."
        case 17:
            return "Это часть RAID-массива Windows, такие диски не поддерживаются."
        case 21:
            return "Не удалось подключить том через fuse-t.\n\(r.text)\n\nПопробуйте переустановить приложение командой из README."
        case 30:
            return "Диск не найден. Возможно, его уже вынули."
        case 50, 51:
            return "Не хватает компонентов (\(r.text)). Запустите установку ещё раз."
        case 60:
            return "Диск защищён от записи переключателем на карте памяти или флешке. Сдвиньте переключатель и вставьте диск заново."
        default:
            return r.text.isEmpty ? "Ошибка \(r.code)." : "\(r.text) (код \(r.code))"
        }
    }
}

// MARK: - Приложение

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var session: DASession?
    private var volumes: [String: NTFSVolume] = [:]   // по bsd
    private var busy: Set<String> = []
    private var autoTried: Set<String> = []
    private var lastActive: [String: ActiveMount] = [:]
    private let queue = DispatchQueue(label: "ntfs.helper")
    private var timer: Timer?

    private var autoMode: Bool {
        get { UserDefaults.standard.bool(forKey: "autoMode") }
        set { UserDefaults.standard.set(newValue, forKey: "autoMode") }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menu.delegate = self
        statusItem.menu = menu
        updateIcon()

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }

        startDiskArbitration()
        lastActive = readActive()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.poll() }

        if !Helper.installed {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.showComponentsAlert() }
        } else if !UserDefaults.standard.bool(forKey: "welcomed") {
            UserDefaults.standard.set(true, forKey: "welcomed")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.showWelcome() }
        }
    }

    // MARK: DiskArbitration

    private func startDiskArbitration() {
        guard let s = DASessionCreate(kCFAllocatorDefault) else { return }
        session = s
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        DARegisterDiskAppearedCallback(s, nil, { disk, ctx in
            guard let ctx = ctx else { return }
            Unmanaged<AppDelegate>.fromOpaque(ctx).takeUnretainedValue().diskChanged(disk, appeared: true)
        }, ctx)
        DARegisterDiskDisappearedCallback(s, nil, { disk, ctx in
            guard let ctx = ctx else { return }
            Unmanaged<AppDelegate>.fromOpaque(ctx).takeUnretainedValue().diskGone(disk)
        }, ctx)
        DARegisterDiskDescriptionChangedCallback(s, nil, nil, { disk, _, ctx in
            guard let ctx = ctx else { return }
            Unmanaged<AppDelegate>.fromOpaque(ctx).takeUnretainedValue().diskChanged(disk, appeared: false)
        }, ctx)
        DASessionScheduleWithRunLoop(s, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
    }

    private func diskChanged(_ disk: DADisk, appeared: Bool) {
        guard let bsdC = DADiskGetBSDName(disk) else { return }
        let bsd = String(cString: bsdC)
        guard let desc = DADiskCopyDescription(disk) as? [String: Any] else { return }
        let kind = (desc[kDADiskDescriptionVolumeKindKey as String] as? String ?? "").lowercased()
        if kind != "ntfs" {
            // том перестал быть NTFS (например, переформатировали)
            if volumes[bsd] != nil && !isOurs(bsd) { volumes[bsd] = nil; updateIcon() }
            return
        }
        let name = desc[kDADiskDescriptionVolumeNameKey as String] as? String ?? "NTFS"
        let size = (desc[kDADiskDescriptionMediaSizeKey as String] as? NSNumber)?.int64Value ?? 0
        let path = (desc[kDADiskDescriptionVolumePathKey as String] as? URL)?.path
        let isInternal = (desc[kDADiskDescriptionDeviceInternalKey as String] as? Bool) ?? false
        var whole = bsd
        if let r = bsd.range(of: #"^disk[0-9]+"#, options: .regularExpression) { whole = String(bsd[r]) }
        let isNew = volumes[bsd] == nil
        volumes[bsd] = NTFSVolume(bsd: bsd, whole: whole, name: name.isEmpty ? "NTFS" : name,
                                  size: size, systemMount: path, isInternal: isInternal)
        updateIcon()

        // Автоматический режим: только для внешних дисков, один раз за подключение
        _ = appeared; _ = isNew
        if autoMode && path != nil && !isInternal && !isOurs(bsd) && !busy.contains(bsd) && !autoTried.contains(bsd) {
            autoTried.insert(bsd)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self = self, self.volumes[bsd] != nil, !self.isOurs(bsd) else { return }
                self.enableWrite(bsd, auto: true)
            }
        }
    }

    private func diskGone(_ disk: DADisk) {
        guard let bsdC = DADiskGetBSDName(disk) else { return }
        let bsd = String(cString: bsdC)
        volumes[bsd] = nil
        autoTried.remove(bsd)
        updateIcon()
    }

    // MARK: Наши подключения (из файлов помощника)

    private func readActive() -> [String: ActiveMount] {
        var res: [String: ActiveMount] = [:]
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: kState) else { return res }
        let mounted = Set(currentMountPoints())
        for f in files where f.hasPrefix("disk") {
            guard let s = try? String(contentsOfFile: kState + "/" + f, encoding: .utf8) else { continue }
            let lines = s.components(separatedBy: "\n")
            guard lines.count >= 2 else { continue }
            let mp = lines[0]
            let pid = Int32(lines[1]) ?? 0
            var alive = false
            if pid > 0 {
                // процесс root: kill вернёт EPERM, но это значит, что он жив
                alive = kill(pid, 0) == 0 || errno == EPERM
            }
            if mounted.contains(mp) || alive {
                res[f] = ActiveMount(mountPoint: mp, pid: pid)
            }
        }
        return res
    }

    private func currentMountPoints() -> [String] {
        var count: Int32 = 0
        var buf: UnsafeMutablePointer<statfs>?
        count = getmntinfo(&buf, MNT_NOWAIT)
        guard count > 0, let b = buf else { return [] }
        return (0..<Int(count)).map { i -> String in
            var m = b[i].f_mntonname
            return withUnsafePointer(to: &m) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) } }
        }
    }

    private func isOurs(_ bsd: String) -> Bool { readActive()[bsd] != nil }

    private func state(of bsd: String) -> VolumeState {
        if busy.contains(bsd) { return .busy }
        if readActive()[bsd] != nil { return .writable }
        if volumes[bsd]?.systemMount != nil { return .readOnly }
        return .notMounted
    }

    private func poll() {
        let now = readActive()
        // том отключили в Finder: сообщаем, когда драйвер дописал данные
        for (bsd, m) in lastActive where now[bsd] == nil && !busy.contains(bsd) {
            let name = (m.mountPoint as NSString).lastPathComponent
            notify("Диск «\(name)» отключён", "Данные сохранены. Если он больше не нужен, его можно вынимать.")
        }
        lastActive = now
        updateIcon()
    }

    // MARK: Действия

    private func enableWrite(_ bsd: String, auto: Bool = false) {
        guard Helper.installed else { showComponentsAlert(); return }
        guard !busy.contains(bsd) else { return }
        busy.insert(bsd); updateIcon()
        let name = volumes[bsd]?.name ?? bsd
        queue.async {
            let r = Helper.run(["mount", bsd])
            DispatchQueue.main.async {
                self.busy.remove(bsd)
                self.lastActive = self.readActive()
                self.updateIcon()
                if r.ok {
                    self.notify("Запись на «\(name)» включена", "Можно копировать файлы. Перед тем как вынуть, нажмите «Извлечь» в меню NTFS.")
                    if !auto, !r.text.isEmpty { NSWorkspace.shared.open(URL(fileURLWithPath: r.text)) }
                } else if !r.cancelled {
                    if r.code == 60 { self.lastActive = self.readActive() }
                    self.alert("Не удалось включить запись на «\(name)»", Helper.explain(r))
                }
            }
        }
    }

    private func disableWrite(_ bsd: String) {
        guard !busy.contains(bsd) else { return }
        busy.insert(bsd); updateIcon()
        queue.async {
            let r = Helper.run(["unmount", bsd])
            DispatchQueue.main.async {
                self.busy.remove(bsd)
                self.lastActive = self.readActive()
                self.updateIcon()
                if !r.ok && !r.cancelled { self.alert("Не удалось выключить запись", Helper.explain(r)) }
            }
        }
    }

    private func eject(_ bsd: String) {
        guard !busy.contains(bsd) else { return }
        let name = volumes[bsd]?.name ?? bsd
        busy.insert(bsd); updateIcon()
        let ours = isOurs(bsd)
        queue.async {
            let r: HelperResult
            if ours || self.hasOursOnSameDisk(bsd) {
                r = Helper.run(["eject", bsd])
            } else {
                // наших томов нет - пароль не нужен
                let whole = bsd.range(of: #"^disk[0-9]+"#, options: .regularExpression).map { String(bsd[$0]) } ?? bsd
                let e = Helper.exec("/usr/sbin/diskutil", ["eject", whole])
                r = HelperResult(ok: e.status == 0, code: e.status == 0 ? 0 : 43,
                                 text: e.status == 0 ? "" : "Не удалось извлечь: закройте файлы с этого диска и повторите", cancelled: false)
            }
            DispatchQueue.main.async {
                self.busy.remove(bsd)
                self.lastActive = self.readActive()
                self.updateIcon()
                if r.ok {
                    self.notify("«\(name)» можно вынимать", "Все данные записаны на диск.")
                } else if !r.cancelled {
                    self.alert("Не удалось извлечь «\(name)»", Helper.explain(r))
                }
            }
        }
    }

    private func hasOursOnSameDisk(_ bsd: String) -> Bool {
        let whole = bsd.range(of: #"^disk[0-9]+"#, options: .regularExpression).map { String(bsd[$0]) } ?? bsd
        return readActive().keys.contains { $0 == whole || $0.hasPrefix(whole + "s") }
    }

    // MARK: Меню

    private func updateIcon() {
        guard let button = statusItem?.button else { return }
        let anyWritable = !readActive().isEmpty
        let anyBusy = !busy.isEmpty
        let symbol = anyBusy ? "externaldrive.badge.timemachine" : (anyWritable ? "externaldrive.badge.checkmark" : "externaldrive")
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "NTFS")
            ?? NSImage(systemSymbolName: "externaldrive", accessibilityDescription: "NTFS") {
            img.isTemplate = true
            button.image = img
            button.title = ""
        } else {
            button.image = nil
            button.title = "NTFS"
        }
        button.toolTip = anyWritable ? "NTFS для Mac: запись включена" : "NTFS для Mac"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let active = readActive()

        let title = NSMenuItem(title: "NTFS для Mac", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())

        if !Helper.installed {
            menu.addItem(item("⚠️ Не установлены компоненты…", #selector(componentsClicked)))
            menu.addItem(.separator())
        }

        // Тома: системные NTFS + наши (после нашего подключения macOS уже не считает их томами)
        var list = volumes
        for (bsd, m) in active where list[bsd] == nil {
            let whole = bsd.range(of: #"^disk[0-9]+"#, options: .regularExpression).map { String(bsd[$0]) } ?? bsd
            list[bsd] = NTFSVolume(bsd: bsd, whole: whole, name: (m.mountPoint as NSString).lastPathComponent,
                                   size: 0, systemMount: nil, isInternal: false)
        }
        let sorted = list.values.sorted { $0.bsd.localizedStandardCompare($1.bsd) == .orderedAscending }

        if sorted.isEmpty {
            let none = NSMenuItem(title: "Вставьте флешку или диск с Windows (NTFS)", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }

        for v in sorted {
            let st = state(of: v.bsd)
            let sizeText = v.size > 0 ? " · " + ByteCountFormatter.string(fromByteCount: v.size, countStyle: .file) : ""
            let head = NSMenuItem(title: "\(v.name)\(sizeText)", action: nil, keyEquivalent: "")
            head.image = NSImage(systemSymbolName: v.isInternal ? "internaldrive" : "externaldrive", accessibilityDescription: nil)
            head.isEnabled = false
            menu.addItem(head)

            let stText: String
            switch st {
            case .writable: stText = "✅ Запись включена"
            case .readOnly: stText = "🔒 Только чтение"
            case .busy: stText = "⏳ Подождите…"
            case .notMounted: stText = "Не подключён"
            }
            let s = NSMenuItem(title: stText, action: nil, keyEquivalent: "")
            s.isEnabled = false
            s.indentationLevel = 1
            menu.addItem(s)

            if st == .readOnly || st == .notMounted {
                menu.addItem(item("Разрешить запись", #selector(enableClicked(_:)), v.bsd, indent: 1))
            }
            if st == .writable {
                menu.addItem(item("Открыть в Finder", #selector(openClicked(_:)), v.bsd, indent: 1))
                menu.addItem(item("Выключить запись", #selector(disableClicked(_:)), v.bsd, indent: 1))
            } else if st == .readOnly {
                menu.addItem(item("Открыть в Finder", #selector(openClicked(_:)), v.bsd, indent: 1))
            }
            if st != .busy {
                menu.addItem(item("Извлечь", #selector(ejectClicked(_:)), v.bsd, indent: 1))
            }
            menu.addItem(.separator())
        }
        if sorted.isEmpty { menu.addItem(.separator()) }

        let a = item("Включать запись автоматически", #selector(toggleAuto))
        a.state = autoMode ? .on : .off
        menu.addItem(a)

        let np = item("Не спрашивать пароль", #selector(toggleSudoers))
        np.state = FileManager.default.fileExists(atPath: kSudoers) ? .on : .off
        menu.addItem(np)

        let l = item("Запускать при входе в систему", #selector(toggleLogin))
        l.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(l)

        menu.addItem(item("Как это работает", #selector(showWelcomeClicked)))
        menu.addItem(item("Проверить компоненты", #selector(componentsClicked)))
        menu.addItem(.separator())

        menu.addItem(item("Реклама: Агентство Добрых Дел - dobroe.agency", #selector(openAgency)))
        menu.addItem(item("Сказать спасибо ❤️", #selector(openThanks)))
        menu.addItem(item("Разработано produmano.kg", #selector(openDev)))
        menu.addItem(.separator())
        menu.addItem(item("Выход", #selector(quit), keyEquivalent: "q"))
    }

    private func item(_ title: String, _ sel: Selector, _ obj: Any? = nil, indent: Int = 0, keyEquivalent: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: keyEquivalent)
        i.target = self
        i.representedObject = obj
        i.indentationLevel = indent
        return i
    }

    @objc private func enableClicked(_ s: NSMenuItem) { if let b = s.representedObject as? String { enableWrite(b) } }
    @objc private func disableClicked(_ s: NSMenuItem) { if let b = s.representedObject as? String { disableWrite(b) } }
    @objc private func ejectClicked(_ s: NSMenuItem) { if let b = s.representedObject as? String { eject(b) } }
    @objc private func openClicked(_ s: NSMenuItem) {
        guard let b = s.representedObject as? String else { return }
        let path = readActive()[b]?.mountPoint ?? volumes[b]?.systemMount
        if let p = path { NSWorkspace.shared.open(URL(fileURLWithPath: p)) }
    }

    @objc private func toggleAuto() {
        autoMode.toggle()
        if autoMode {
            autoTried.removeAll()
            if !FileManager.default.fileExists(atPath: kSudoers) {
                alert("Автоматическая запись включена",
                      "Когда вы вставите NTFS-флешку, приложение само включит запись. Сейчас при этом будет появляться запрос пароля. Чтобы его не было, включите в меню «Не спрашивать пароль».")
            }
            // включить запись на уже вставленных внешних дисках
            for v in volumes.values where !v.isInternal && !isOurs(v.bsd) && v.systemMount != nil {
                autoTried.insert(v.bsd)
                enableWrite(v.bsd, auto: true)
            }
        }
    }

    @objc private func toggleSudoers() {
        let on = FileManager.default.fileExists(atPath: kSudoers)
        guard Helper.installed else { showComponentsAlert(); return }
        queue.async {
            // здесь пароль спрашивается всегда: правило меняет только администратор
            let cmd = Helper.shellQuote(kHelper) + (on ? " sudoers-off" : " sudoers-on")
            let script = "do shell script \"\(cmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" with prompt \"NTFS для Mac: изменить запрос пароля.\" with administrator privileges"
            let r = Helper.exec("/usr/bin/osascript", ["-e", script])
            DispatchQueue.main.async {
                if r.status != 0 && !r.err.contains("-128") {
                    self.alert("Не получилось", r.err)
                }
            }
        }
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            alert("Не получилось изменить автозапуск", error.localizedDescription)
        }
    }

    @objc private func componentsClicked() { showComponentsAlert() }
    @objc private func showWelcomeClicked() { showWelcome() }
    @objc private func openAgency() { NSWorkspace.shared.open(URL(string: kAgencyURL)!) }
    @objc private func openThanks() { NSWorkspace.shared.open(URL(string: kThanksURL)!) }
    @objc private func openDev() { NSWorkspace.shared.open(URL(string: kDevURL)!) }

    @objc private func quit() {
        if !readActive().isEmpty {
            let a = NSAlert()
            a.messageText = "Запись останется включённой"
            a.informativeText = "Диски с включённой записью продолжат работать и без приложения. Перед тем как вынуть флешку, извлеките её в Finder и подождите пару секунд."
            a.addButton(withTitle: "Выйти")
            a.addButton(withTitle: "Отмена")
            NSApp.activate(ignoringOtherApps: true)
            if a.runModal() != .alertFirstButtonReturn { return }
        }
        NSApp.terminate(nil)
    }

    // MARK: Окна и уведомления

    private func showWelcome() {
        alert("NTFS для Mac",
              """
              Бесплатная запись на флешки и диски с Windows (NTFS).

              1. Вставьте флешку.
              2. Нажмите на значок диска в строке меню → «Разрешить запись».
              3. Перед тем как вынуть флешку, нажмите «Извлечь».

              Внутри открытые ntfs-3g и fuse-t, без драйвера ядра и без отключения защиты macOS. Если Windows на диске не завершила работу до конца, приложение не будет писать на него, чтобы не повредить файлы.

              Реклама: Агентство Добрых Дел - маркетинг, сайты, реклама. dobroe.agency
              """)
    }

    private func showComponentsAlert() {
        let fm = FileManager.default
        func mark(_ ok: Bool) -> String { ok ? "✅" : "❌" }
        let fuse = fm.fileExists(atPath: kFuseT)
        let ntfs = fm.isExecutableFile(atPath: kNTFS3G)
        let helper = fm.isExecutableFile(atPath: kHelper)
        let text = """
        \(mark(fuse)) fuse-t
        \(mark(ntfs)) ntfs-3g
        \(mark(helper)) служебный помощник
        \(mark(fm.fileExists(atPath: kSudoers))) запись без пароля (необязательно)

        \(fuse && ntfs && helper ? "Всё на месте." : "Чтобы установить недостающее, выполните в Терминале команду установки из описания на GitHub.")
        """
        let a = NSAlert()
        a.messageText = "Компоненты"
        a.informativeText = text
        a.addButton(withTitle: "OK")
        if !(fuse && ntfs && helper) { a.addButton(withTitle: "Открыть инструкцию") }
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(URL(string: kRepoURL)!) }
    }

    private func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    private func notify(_ title: String, _ body: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }
}

@main
struct NTFSForMacApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
