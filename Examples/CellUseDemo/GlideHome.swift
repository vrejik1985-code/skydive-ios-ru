import SwiftUI
import SafariServices
import UniformTypeIdentifiers

private struct ApprovalPage: Identifiable {
    let url: URL
    let id = UUID()
}

private struct ApprovalBrowser: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url:url)
    }
    func updateUIViewController(_ controller:SFSafariViewController,context:Context) {}
}

struct GlideHome: View {
    @State private var model = ProbeModel()
    @State private var account = GlideAccount()
    @State private var live = GlideLive()
    @AppStorage("glide.connectedOnce") private var returning = false
    @State private var reconnect: Task<Void,Never>?
    private var canStart: Bool { returning || model.phoneReady }
    @State private var login: Task<Void,Never>?
    @State private var settings = false
    @State private var setup = false
    @State private var authorize = false
    @State private var page: ApprovalPage?
    @State private var usingCode = false
    @State private var copied = false
    @AppStorage("skydive.shareConsent.v2") private var shareConsent = false
    @State private var share = false
    @State private var problem = ""
    @State private var showReply = false
    @State private var inbox = ReplyInbox.shared
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric private var orbSize = 164.0
    private let ink = Color(red:0.09,green:0.16,blue:0.26)
    private let blue = Color(red:0.14,green:0.35,blue:0.88)
    private var title: String {
        if reconnect != nil { return "Подготовка…" }
        if live.connected {
            if let issue = live.issue { return issue.title }
            if live.paused { return "На паузе" }
            if live.quietInput { return "Звук не обнаружен" }
            if let note = live.note {
                switch note.kind {
                case .reply: return "Ответ"
                case .done: return "Готово"
                case .help: return "Нужна помощь"
                case .progress: return "Выполняю"
                }
            }
            return live.audioReady ? "Слушаю" : "Подключение…"
        }
        if live.active { return "Подключение…" }
        if account.busy { return account.code.isEmpty ? "Подключение…" : "Подтвердите вход в OpenAI" }
        if !account.signedIn { return "Поговорите со своим iPhone" }
        return canStart ? "Готовы начать?" : "Подключите этот iPhone"
    }
    private var subtitle: String {
        if reconnect != nil { return "Держите iPhone вертикально, пока Skydive подключается." }
        if let issue = live.issue { return issue.hint }
        if live.active { return live.quietInput || live.paused ? live.message : live.note?.text ?? live.message }
        if account.busy {
            if account.code.isEmpty { return "Завершите вход в OpenAI." }
            return copied ? "Вставьте код на странице OpenAI и подтвердите вход. Нажмите «Готово», чтобы вернуться." : "Скопируйте код и откройте OpenAI одним нажатием."
        }
        if !account.signedIn { return "Управляйте приложениями голосом." }
        return canStart ? "При запуске сеанса экран и микрофон передаются OpenAI." : "Настройте показ экрана и управление касаниями."
    }
    private var actionTitle: String {
        if reconnect != nil { return "Отмена" }
        if live.active { return "Завершить сеанс" }
        if account.busy { return "Отменить вход" }
        if !account.signedIn { return "Подключить ChatGPT" }
        return canStart ? "Начать сеанс" : "Настроить управление"
    }

    private func handleShortcut() {
        guard phase == .active, SkydiveLaunch.shared.consume() else { return }
        guard !live.active, reconnect == nil, !account.busy, !setup, !authorize,
              !share, !inbox.presented, page == nil else { return }
        if settings {
            settings = false
            problem = "Настройки закрыты. Когда будете готовы, нажмите «Начать сеанс»."
            return
        }
        account.restoreIfNeeded()
        beginSharing()
    }

    private func beginSharing() {
        if !account.signedIn { usingCode = false; authorize = true }
        else if !canStart { setup = true }
        else if shareConsent { startSession() }
        else { share = true }
    }

    private func startSession() {
        guard reconnect == nil, !live.active, account.signedIn else { return }
        problem = ""
        let tap = ProcessInfo.processInfo.systemUptime
        reconnect = Task { @MainActor in
            defer { reconnect = nil }
            do {
                guard !Task.isCancelled else { return }
                let meter = Task { await account.usage() }
                do { try await model.restorePhone() }
                catch { meter.cancel(); throw error }
                guard !Task.isCancelled, phase == .active, !model.backgrounded, account.signedIn else {
                    meter.cancel()
                    if !model.closing { await model.stop() }
                    return
                }
                live.start(model,account,meter:meter,tappedAt:tap)
            } catch {
                guard !Task.isCancelled else { return }
                switch error as? GlideReconnectError {
                case .pairing, .choose: setup = true
                case .tunnel: problem = "Skydive не удалось запустить локальный VPN. Проверьте другие активные VPN и повторите попытку."
                case .network: problem = "Проверьте Wi-Fi и разрешение Skydive на доступ к локальной сети."
                case .portrait: problem = "Держите iPhone вертикально и снова нажмите «Начать»."
                case .busy: problem = "Управление телефоном занято. Повторите попытку чуть позже."
                default:
                    switch model.lastFailure {
                    case .needsPairing, .corruptPairingRecord, .peerAuthenticationFailed:
                        problem = "Не удалось проверить сопряжение. Откройте «Настройки» → «Управление телефоном» и выполните сопряжение снова."
                    case .developerModeDisabled: problem = "Включите режим разработчика в разделе «Конфиденциальность и безопасность» настроек iPhone."
                    case .deviceLocked: problem = "Разблокируйте iPhone и повторите попытку."
                    default: problem = "Skydive не удалось подключиться к iPhone. Проверьте Wi-Fi и повторите запуск."
                    }
                }
            }
        }
    }

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.height < 690 || textSize >= .xxLarge
            let content = VStack(spacing:0) {
                HStack(spacing:7) { Image("SkydiveMark").resizable().frame(width:23,height:23); Text("Skydive") }.font(.title2.bold()).padding(.top,compact ? 16 : 26)
                    .frame(maxWidth:.infinity)
                    .overlay(alignment:.topLeading) {
                        if account.signedIn {
                            Button { inbox.open() } label: {
                                Image(systemName:"bubble.left.and.text.bubble.right").font(.title3).padding(12)
                            }.accessibilityLabel("Ответы").padding(.top,14).disabled(reconnect != nil)
                        }
                    }
                    .overlay(alignment:.topTrailing) {
                        Button { settings = true } label: {
                            Image(systemName:"gearshape").font(.title3).padding(12)
                        }.accessibilityLabel("Настройки")
                        .padding(.top,14).disabled(live.active || account.busy || reconnect != nil)
                    }
                Spacer(minLength:compact ? 12 : 30)
                let d = min(orbSize,geo.size.width*0.46,geo.size.height*(compact ? 0.15 : 0.25))
                SkydiveBloom(size:d,listening:live.streaming,
                             visible:!setup && !settings && page == nil && !share && !authorize)
                    .scaleEffect(reduceMotion ? 1 : (live.streaming ? 1.055 : (live.active || reconnect != nil ? 0.96 : 1)))
                    .animation(reduceMotion ? nil : .spring(duration:0.45,bounce:0.19),value:live.streaming)
                    .animation(reduceMotion ? nil : .easeInOut(duration:0.22),value:live.active || reconnect != nil)
                Text(title).font(.system(size:30,weight:.bold)).tracking(-0.9).padding(.top,compact ? 16 : 40)
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : .easeInOut(duration:0.2),value:title)
                Text(verbatim:subtitle)
                    .lineLimit(live.note == nil ? nil : 3)
                    .privacySensitive(live.note != nil)
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : .easeInOut(duration:0.2),value:subtitle)
                    .font(.body).lineSpacing(3).foregroundStyle(ink.opacity(0.73))
                    .frame(maxWidth:320).fixedSize(horizontal:false,vertical:true).padding(.top,12)
                if live.note != nil && !live.quietInput {
                    Button("Читать полностью") {
                        if let saved = inbox.items.first, saved.note == live.note { inbox.open(saved.id) }
                        else { showReply = true }
                    }
                        .font(.subheadline.weight(.medium)).padding(.top,8)
                }
                if !account.code.isEmpty {
                    Text(account.code).font(.title2.monospaced().bold()).privacySensitive().padding(.vertical,14)
                    Button {
                        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier:account.code]],
                            options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(120)])
                        copied = true
                        page = ApprovalPage(url:URL(string:"https://auth.openai.com/codex/device")!)
                    } label: {
                        Label("Скопировать код и открыть OpenAI",systemImage:"doc.on.doc")
                    }.buttonStyle(.borderedProminent)
                } else if account.busy {
                    ProgressView().padding(.top,16)
                }
                if live.connected {
                    Button {
                        if live.paused { live.resumeFromButton(model) } else { live.pause() }
                    } label: {
                        Label(live.needsUnmute ? "Включить микрофон и продолжить" : live.paused ? "Продолжить" : "Пауза",systemImage:live.paused ? "play.fill" : "pause.fill")
                            .font(.subheadline.weight(.semibold)).padding(.horizontal,20).frame(minHeight:46)
                            .background(.white.opacity(0.85),in:Capsule())
                    }.buttonStyle(.plain).padding(.top,22)
                }
                if !live.active && !account.busy && reconnect == nil {
                    if !problem.isEmpty { Text(problem).foregroundStyle(.red).padding(.top,16) }
                    else if !live.message.isEmpty && account.signedIn {
                        Text(live.message).font(.subheadline).foregroundStyle(.secondary).padding(.top,14)
                    }
                }
                Spacer(minLength:compact ? 16 : 40)
                Button {
                    if let reconnect { reconnect.cancel() }
                    else if live.active { live.stop() }
                    else if account.busy { login?.cancel() }
                    else { beginSharing() }
                } label: {
                    HStack(spacing:10) {
                        if live.active { Image(systemName:"stop.fill") }
                        else if reconnect == nil && !account.busy && account.signedIn && canStart {
                            Image(systemName:"waveform").font(.title3.weight(.semibold))
                        }
                        Text(actionTitle).font(.headline)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal,20).padding(.vertical,15)
                    .frame(maxWidth:.infinity,minHeight:60)
                    .background {
                        Capsule().fill(LinearGradient(colors:live.active
                            ? [Color(red:0.85,green:0.17,blue:0.23),Color(red:0.72,green:0.08,blue:0.17)]
                            : [Color(red:0.07,green:0.42,blue:0.92),blue,Color(red:0.18,green:0.23,blue:0.78)],
                            startPoint:.topLeading,endPoint:.bottomTrailing))
                            .overlay(Capsule().strokeBorder(.white.opacity(0.24),lineWidth:1))
                            .shadow(color:(live.active ? Color.red : blue).opacity(0.20),radius:14,y:7)
                    }
                    .contentShape(Capsule())
                }.buttonStyle(.plain).frame(maxWidth:380)
                    .animation(reduceMotion ? nil : .easeInOut(duration:0.24),value:live.active)
                if !account.busy && !account.signedIn {
                    Button("Войти с помощью кода") { usingCode = true; authorize = true }
                        .font(.subheadline).padding(.top,16)
                }
                if live.streaming {
                    Label("Экран и микрофон передаются OpenAI",systemImage:"dot.radiowaves.left.and.right")
                        .font(.footnote).foregroundStyle(ink.opacity(0.75)).padding(.top,18)
                } else if !live.active && account.signedIn && canStart && reconnect == nil {
                    Text("Можно приостановить или завершить в любой момент").font(.footnote).foregroundStyle(ink.opacity(0.67))
                        .padding(.top,18)
                }
                Color.clear.frame(height:compact ? 12 : 30).accessibilityHidden(true)
            }.padding(.horizontal,24)
            if textSize.isAccessibilitySize {
                ScrollView { content.frame(minHeight:geo.size.height) }
                    .scrollBounceBehavior(.basedOnSize)
            } else {
                content.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }
        .multilineTextAlignment(.center).foregroundStyle(ink).tint(blue)
        .background(LinearGradient(colors:[Color(red:0.88,green:0.94,blue:1),Color(red:0.98,green:0.99,blue:1)],startPoint:.top,endPoint:.bottom).ignoresSafeArea())
        .preferredColorScheme(.light)
        .sensoryFeedback(.impact(weight:.light,intensity:0.75),trigger:live.connected) { was, now in !was && now }
        .sensoryFeedback(.impact(weight:.medium,intensity:0.85),trigger:live.connected) { was, now in was && !now }
        .onChange(of:live.note) { _, note in if note == nil { showReply = false } }
        .onChange(of:account.signedIn) { _, signedIn in
            if !signedIn { inbox.presented = false; inbox.clear() }
        }
        .sheet(isPresented:$inbox.presented) { ReplyHistory(live:live,inbox:inbox) }
        .sheet(isPresented:$showReply) {
            NavigationStack {
                ScrollView {
                    Text(verbatim:live.note?.text ?? "").privacySensitive()
                        .frame(maxWidth:.infinity,alignment:.leading).padding()
                }.navigationTitle("Skydive").navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Готово") { showReply = false } }
                    .safeAreaInset(edge:.bottom) {
                        Button("Завершить сеанс",role:.destructive) { live.stop() }.padding()
                    }
            }.presentationDetents([.medium,.large])
        }
        .sheet(isPresented:$settings) {
            SkydiveSettings(model:model,account:account,diagnostics:live.diagnostics)
                .onDisappear { if !account.signedIn { problem = "" } }
        }
        .sheet(isPresented:$setup) {
            NavigationStack {
                PhoneSetup(model:model)
            }
        }
        .onChange(of:account.browserURL) { _, url in
            page = url.map { ApprovalPage(url:$0) }
        }
        .onChange(of:account.busy) { _, busy in
            if !busy { page = nil }
        }
        .sheet(item:$page,onDismiss:{
            if account.browserURL != nil { login?.cancel() }
        }) { browser in
            ApprovalBrowser(url:browser.url).ignoresSafeArea()
        }
        .alert("Подключить ChatGPT?",isPresented:$authorize) {
            Button("Продолжить") {
                problem = ""
                login = Task {
                    copied = false
                    do {
                        if usingCode { try await account.login() }
                        else { try await account.browserLogin() }
                    }
                    catch { if !Task.isCancelled { problem = error.localizedDescription } }
                }
            }
            Button("Отмена",role:.cancel) {}
        } message: {
            Text("Войдите на странице OpenAI. Может появиться запрос доступа к Codex. Это неофициальный клиент; данные входа сохраняются в связке ключей iPhone до выхода из аккаунта. Экран и микрофон во время входа не передаются.")
        }
        .alert("Показать экран и включить микрофон?",isPresented:$share) {
            Button("Начать") { shareConsent = true; startSession() }
            Button("Отмена",role:.cancel) {}
        } message: {
            Text("При запуске сеанса или команды Start Skydive экран и микрофон, включая видимые уведомления, передаются OpenAI. Передача продолжается после возвращения сюда, пока вы не нажмёте «Пауза» или «Завершить сеанс».")
        }
        .onChange(of:SkydiveLaunch.shared.pending,initial:true) { _,_ in handleShortcut() }
        .onChange(of:phase) { _, phase in
            if phase == .background { reconnect?.cancel(); live.background(true) }
            if phase == .active { account.restoreIfNeeded(); live.background(false) }
            model.sceneChanged(isBackground:phase == .background, streamingAudio:live.streaming)
            if phase == .active { handleShortcut() }
        }
    }
}

private struct SkydiveSettings: View {
    let model: ProbeModel
    let account: GlideAccount
    let diagnostics: GlideDiagnostics
    @Environment(\.dismiss) private var dismiss
    @AppStorage("skydive.shareConsent.v2") private var consent = false
    @AppStorage("launch.disabled") private var launchDisabled = false
    @AppStorage("launch.alarmRoutine") private var alarmRoutine = false
    @State private var checkingPhone = false
    @State private var screenCheck = ""
    @State private var confirmSignOut = false

    private func runPhoneCheck() async {
        defer { checkingPhone = false }
        screenCheck = "Проверка захвата экрана…"
        do {
            try await model.restorePhone()
            try Task.checkCancellation()
            screenCheck = "Захват экрана работает."
        } catch {
            screenCheck = "Не удалось подключиться. Проверьте управление телефоном и повторите попытку."
        }
        if !model.closing && (model.hasSession || model.connecting) { await model.stop() }
    }
    @State private var logoutError = false
    @State private var destination: Destination?
    private enum Destination: String, Identifiable {
        case phone, usage
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button { destination = .phone } label: {
                        Label("Управление телефоном",systemImage:"iphone")
                    }
                    NavigationLink {
                        Form {
                            Section("Настройка кнопки действий") {
                                Text("1. Откройте настройки iPhone и выберите «Кнопка действия».")
                                Text("2. Выберите «Команда», затем нажмите «Выбрать команду».")
                                Text("3. Найдите команду Start Skydive и выберите её.")
                            }
                            Section {
                                Text("Нажмите и удерживайте кнопку действия, чтобы открыть Skydive. При необходимости разблокируйте iPhone.")
                                Text("После настройки это запустит передачу экрана и микрофона в OpenAI. Настройка подтверждения передачи сохраняется.")
                            }
                        }.navigationTitle("Кнопка действия")
                    } label: {
                        Label("Кнопка действия",systemImage:"button.vertical.left.press")
                    }
                    NavigationLink { MicrophoneCheck() } label: {
                        Label("Проверить микрофон",systemImage:"mic")
                    }
                    Button { destination = .usage } label: {
                        Label("Лимиты и история",systemImage:"chart.bar")
                    }
                }
                Section {
                    Toggle("Открывать приложения напрямую",isOn:Binding(get:{ !launchDisabled },set:{ launchDisabled = !$0 }))
                    if !launchDisabled { Toggle("Использовать мою команду будильника",isOn:$alarmRoutine) }
                } footer: {
                    if alarmRoutine && !launchDisabled {
                        Text("Скажите «Запусти мою команду будильника», чтобы один раз за сеанс выполнить сохранённую команду Skydive Alarms. Включайте только если доверяете её действиям.")
                    } else if !launchDisabled {
                        Text("Часы, Spotify и Карты можно открывать без поиска. Для будильника нужна доверенная команда Skydive Alarms.")
                    }
                }
                ReplyPreferences()
                Section {
                    Button { checkingPhone = true } label: {
                        HStack {
                            Label("Проверить управление",systemImage:"checkmark.circle")
                            Spacer()
                            if checkingPhone { ProgressView() }
                        }
                    }
                    if !screenCheck.isEmpty {
                        Label(screenCheck,systemImage:"iphone").font(.subheadline)
                    }
                } footer: {
                    Text("Локальная проверка экрана через VPN. Сеанс ChatGPT не запускается.")
                }
                if account.signedIn {
                    if consent {
                        Section {
                            Button("Спрашивать перед передачей в следующий раз") { consent = false }
                        } footer: {
                            Text("При запуске экран и микрофон передаются OpenAI до приостановки или остановки.")
                        }
                    }
                    Section {
                        Button("Выйти",role:.destructive) { confirmSignOut = true }
                    }
                }
                Section {
                    let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "—"
                    let build = Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "—"
                    LabeledContent("Skydive",value:"\(version) (build \(build))")
                } footer: {
                    Text("Неофициальный клиент для личного использования.")
                }
            }
            .disabled(checkingPhone)
            .interactiveDismissDisabled(checkingPhone)
            .task(id:checkingPhone) { if checkingPhone { await runPhoneCheck() } }
            .navigationTitle("Настройки")
            .toolbar { Button("Готово") { dismiss() }.disabled(checkingPhone) }
            .sheet(item:$destination) { item in
                switch item {
                case .phone: NavigationStack { PhoneSetup(model:model) }
                case .usage: RunDetails(diagnostics:diagnostics,account:account)
                }
            }
            .confirmationDialog("Выйти из Skydive?",isPresented:$confirmSignOut,titleVisibility:.visible) {
                Button("Выйти",role:.destructive) {
                    do { try account.logout(); consent = false; dismiss() }
                    catch { logoutError = true }
                }
            }
            .alert("Не удалось выйти",isPresented:$logoutError) {
                Button("OK",role:.cancel) {}
            } message: { Text("Разблокируйте iPhone и повторите попытку.") }
        }
        .multilineTextAlignment(.leading)
    }
}

private struct RunDetails: View {
    let diagnostics: GlideDiagnostics
    let account: GlideAccount
    @State private var usage: AccountUsage?
    @State private var loading = true
    @State private var measuring = true
    @State private var history: [GlideReport] = []
    @State private var selected = 0
    @State private var confirmDelete = false

    private func label(_ index: Int) -> String {
        let stamp = history[index].startedAt?.formatted(date:.abbreviated,time:.standard) ?? "Предыдущий сеанс"
        return index == 0 ? "Последний · " + stamp : stamp
    }
    @Environment(\.dismiss) private var dismiss
    @State private var failed = false

    var body: some View {
        NavigationStack {
            List {
                if account.signedIn {
                    Section("Лимиты аккаунта") {
                        if let usage {
                            ForEach(usage.windows.indices,id:\.self) { i in
                                let window = usage.windows[i]
                                VStack(alignment:.leading,spacing:5) {
                                    LabeledContent(window.label,value:window.remaining + " left")
                                    ProgressView(value:100-window.used_percent,total:100)
                                    Text("Сброс: " + Date(timeIntervalSince1970:Double(window.reset_at)).formatted(date:.abbreviated,time:.shortened))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        } else if loading { ProgressView() }
                        else { Text("Лимиты аккаунта недоступны. Потяните вниз для обновления.") }
                    }
                }
                if history.indices.contains(selected) {
                    let run = history[selected]
                    Section("История сеансов") {
                        Picker("Run",selection:$selected) {
                            ForEach(history.indices,id:\.self) { i in Text(label(i)).tag(i) }
                        }.pickerStyle(.navigationLink)
                        if let build = run.build { LabeledContent("Сборка",value:build) }
                        LabeledContent("Выполненные действия",value:String(run.accepted))
                        LabeledContent("Отклонённые команды",value:String(run.declined))
                        let helps = run.actions.filter { $0.notice == .help }
                        if let last = helps.last {
                            let resumed = run.actions.contains { $0.atMs > last.atMs && $0.result == .accepted }
                            LabeledContent("Показана помощь",value:String(helps.count))
                            LabeledContent("Ввод после последней помощи",value:resumed ? "Yes" : "Нет")
                        }
                        if let last = run.performance?.lastInputMs {
                            LabeledContent("Время после последнего ввода",value:String(format:"%.1f s",Double(max(0,run.durationMs-last))/1000))
                        }
                        if let timeouts = run.performance?.navigationTimeouts {
                            LabeledContent("Тайм-ауты обновления экрана",value:String(timeouts))
                        }
                    }

                    Section {
                        LabeledContent("Время передачи",value:"\(run.sharingMs/1000) s")
                        if let changes = run.usageChange, !changes.isEmpty {
                            ForEach(changes.indices,id:\.self) { i in
                                let change = changes[i]
                                let label = change.seconds == 604800 ? "Недельный" : "\(change.seconds/3600) hour"
                                LabeledContent(label,value:change.points == 0 ? "Изменений не видно" : String(format:"%.2f%% used",change.points))
                            }
                        } else if measuring && selected == 0 { Text("Проверка расхода лимита…").foregroundStyle(.secondary) }
                        else { Text("Пока нет сопоставимых данных об использовании.").foregroundStyle(.secondary) }
                    } header: { Text("Оценка расхода") }
                    footer: { Text("Расчёт по изменениям аккаунта в ходе сеанса. Другие сеансы, округление и задержки обновления могут влиять на оценку.") }

                    if let perf = run.performance {
                        Section {
                            if let span = perf.inputSpanMs {
                                LabeledContent("От первого до последнего ввода",value:String(format:"%.2f s",Double(span)/1000))
                            }
                            if let frames = perf.navigationFrames, frames > 0 {
                                LabeledContent("Обновление экрана после перехода",value:"\((perf.navigationDelayMs ?? 0)/frames) ms avg")
                            }
                            if let packets = perf.audioPackets {
                                LabeledContent("Отправлено аудиопакетов",value:String(packets))
                                LabeledContent("Отправлено видеопакетов",value:String(perf.videoPackets ?? 0))
                                if let signal = perf.signalDetected {
                                    LabeledContent("Сигнал WebRTC",value:signal ? "Обнаружен" : "Тишина")
                                }
                                if let signal = perf.microphoneSignal {
                                    LabeledContent("Сигнал микрофона",value:signal ? "Обнаружен" : "Тишина")
                                }
                                if let count = perf.audioRestarts {
                                    LabeledContent("Повторные попытки микрофона",value:String(count))
                                }
                            }
                            if let taps = perf.tapFrames, taps > 0 {
                                LabeledContent("Обновление экрана после касания",value:"\((perf.tapDelayMs ?? 0)/taps) ms avg")
                            }
                            if let moving = perf.movingFrames {
                                LabeledContent("Пропущенные движущиеся кадры",value:String(moving))
                            }
                            if let hits = perf.settleLimitHits {
                                LabeledContent("Ожидания прокрутки до 2 секунд",value:String(hits))
                            }
                            LabeledContent("Заблокированные устаревшие команды",value:String(run.actions.filter { $0.result == .oldView }.count))
                            LabeledContent("Пакеты команд",value:String(perf.batches))
                            LabeledContent("Ожидание кадров",value:"\(perf.frameWaitMs) ms")
                            LabeledContent("Команды ожидания",value:String(format:"%.2f s",Double(perf.sleepMs)/1000))
                            LabeledContent("Среднее время обработки кадра",value:"\(perf.renderMs/max(1,perf.rendered)) ms")
                            LabeledContent("Пропущенные повторные кадры",value:String(perf.skipped))
                        } header: { Text("Производительность") }
                        footer: { Text("Обработка кадров включает изменение размера и проверку повторов. Время ввода не учитывает запуск и финальный голосовой ответ.") }
                    }
                    Section("Сеанс") {
                        LabeledContent("Причина завершения",value:run.end?.rawValue ?? "Неполный отчёт")
                        if let code = run.serviceCode {
                            LabeledContent("Ошибка сервиса",value:code)
                            if let matched = run.errorReferencesLastReply {
                                LabeledContent("Ошибка ссылается на последний ответ",value:matched ? "Yes" : "No")
                            }
                            if let ms = run.errorAfterReplyMs {
                                LabeledContent(ms < 0 ? "Ошибка до ответа" : "Ошибка после ответа",value:"\(abs(ms)) ms")
                            }
                            if let ms = run.errorQueueMs { LabeledContent("Ошибка в очереди",value:"\(ms) ms") }
                        }
                        LabeledContent("Длительность",value:"\(run.durationMs/1000) s")
                        if let ms = run.phoneSetupMs { LabeledContent("Настройка телефона",value:"\(ms) ms") }
                        if let ms = run.firstSoundMs { LabeledContent("От запуска до первого звука",value:"\(ms) ms") }
                        if let ms = run.connectionMs { LabeledContent("Живое подключение",value:"\(ms) ms") }
                        LabeledContent("Прерывания звука",value:String(run.interruptions))
                        LabeledContent("Кадров экрана в секунду",value:String(format:"%.1f",run.fps))
                        LabeledContent("Средний возраст кадра",value:"\(run.meanFrameAgeMs) ms")
                        LabeledContent("Задержки управления",value:String(run.stalls))
                    }
                    Section("Хронология · новые сверху") {
                        if run.omitted > 0 { Text("Пропущено ранних событий: \(run.omitted)") }
                        ForEach(run.actions.indices.reversed(),id:\.self) { i in
                            let action = run.actions[i]
                            RunEventRow(action:action)
                        }
                    }
                    Section {
                        Button("Удалить историю",role:.destructive) { confirmDelete = true }
                            .confirmationDialog("Удалить все локальные отчёты о сеансах?",isPresented:$confirmDelete,titleVisibility:.visible) {
                                Button("Удалить все отчёты",role:.destructive) {
                                    do { try diagnostics.delete(); dismiss() } catch { failed = true }
                                }
                            }
                        if failed { Text("Не удалось удалить отчёт.") }
                    } footer: {
                        Text("20 последних сеансов сохраняются на iPhone. В отчётах есть время и категории действий, но нет снимков экрана, аудио, текста ввода или ответов.")
                    }
                } else {
                    Text("Отчётов пока нет. После следующего сеанса здесь появится отчёт.")
                }
            }
            .navigationTitle("Лимиты и история")
            .task {
                history = diagnostics.history()
                usage = await account.usage()
                loading = false
                await diagnostics.waitForUsage()
                history = diagnostics.history()
                measuring = false
            }
            .refreshable { usage = await account.usage() }
            .toolbar { Button("Готово") { dismiss() } }
        }
    }
}

private struct RunEventRow: View {
    let action: GlideReport.Action
    var body: some View {
        VStack(alignment:.leading,spacing:4) {
            HStack {
                Text(action.notice?.rawValue.capitalized ?? action.kind.rawValue.capitalized)
                    .font(.subheadline.weight(.medium))
                if let scroll = action.scroll { Text(scroll.rawValue).font(.caption) }
                Spacer()
                Text(String(format:"%.2f s",Double(action.atMs)/1000)).monospacedDigit()
            }
            if action.notice == nil {
                Text("\(action.result.rawValue) · \(action.durationMs) ms")
                if let link = action.link { Text(link.label) }
                if let pickup = action.pickupMs, let service = action.serviceMs {
                    Text("Получение \(pickup) мс · Сервис \(service) мс")
                }
                if let ms = action.screenMs { Text("Экран обновлён за \(ms) мс") }
                if action.timedOut == true { Text("Время ожидания обновления экрана истекло").foregroundStyle(.orange) }
                if let delay = action.queueMs, delay > 0 { Text("В очереди \(delay) мс") }
            }
        }.font(.caption).foregroundStyle(.secondary)
    }
}
