import SwiftUI
import RefineCore

struct ReviewPracticeSidebarView: View {
    @Bindable var model: HistoryModel
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
            GlassSectionHeader(
                "复盘与练习",
                subtitle: "本地读写诊断、真实语料微练习和今日温习"
            ) {
                if case .loading = model.reviewPhase {
                    GlassStatusBadge(text: "加载中", tone: .neutral, isBusy: true)
                } else if let badge = model.reviewBadgeText {
                    GlassStatusBadge(text: badge, tone: .neutral, monospaced: true)
                } else {
                    GlassStatusBadge(text: "本地计算", tone: .neutral)
                }
            }

            if case .failed(let message) = model.reviewPhase {
                ArchiveLoadErrorCard(message: message) {
                    model.reloadReviewPractice()
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: GlassMetrics.controlSpacing) {
                        sidebarRow(title: "今日温习", detail: todayDetail)
                        sidebarRow(title: "顽固盲区", detail: "\(model.diagnosis.stubbornBlindSpots.count) 条")
                        sidebarRow(title: "写不出的表达", detail: "\(model.diagnosis.unusedExpressions.count) 条")
                        sidebarRow(title: "场景画像", detail: "\(model.diagnosis.appPortraits.count) 个应用")
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
    }

    private var todayDetail: String {
        if model.reviewQueue.recommended.isEmpty {
            return "今天没有到期卡片"
        }
        return "推荐 \(model.reviewQueue.recommended.count) 张"
    }

    private func sidebarRow(title: String, detail: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.primary)
            Spacer()
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: RefineTheme.Radius.row, style: .continuous)
                .fill(RefineTheme.controlFill(reduceTransparency: reduceTransparency))
        }
    }
}

struct ReviewPracticeDetailView: View {
    @Bindable var model: HistoryModel
    @Environment(\.historyTextLens) private var historyText
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
                if let notice = model.reviewNotice {
                    GlassNoticeBanner(notice, tone: .neutral, icon: "info.circle")
                }

                if let leechCard = model.activeLeechCard {
                    leechRescueCard(card: leechCard)
                }

                if let session = model.practiceSession {
                    practiceCard(session)
                }

                srsTuningAndHabitCard
                diagnosisSection
                weeklyNoteSection
                practiceEmptySection
                reviewQueueSection
            }
            .padding(GlassMetrics.pagePadding)
        }
        .scrollContentBackground(.hidden)
        .background {
            if reduceTransparency {
                Color(nsColor: .windowBackgroundColor)
            }
        }
    }

    private var srsTuningAndHabitCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("记忆调优与每日微习惯")
                        .font(.headline)
                    Spacer()
                    if let habit = model.dailyHabitSnapshot {
                        GlassStatusBadge(
                            text: habit.isFloorMet
                                ? "今日保底已达标 (\(habit.completedUnits)/\(habit.floorTarget))"
                                : "今日 \(habit.completedUnits)/\(habit.floorTarget) 张",
                            tone: habit.isFloorMet ? .positive : .neutral,
                            monospaced: true
                        )
                    }
                }

                if let habit = model.dailyHabitSnapshot {
                    Text("近 30 天活跃 \(habit.activeDaysLast30.count) 天 · 本周新掌握 \(habit.weeklyMasteredCount) 个表达（漏签自动冷静恢复，不清零累计成果）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    RefineSegmentedControl(
                        selection: model.reviewPreferences.srsTargetRetention,
                        options: SRSTargetRetention.allCases.map { .init(value: $0, label: $0.titleZh) },
                        onSelect: { model.setSRSTargetRetention($0) }
                    )
                    Spacer(minLength: 4)
                    Button("本地校准曲线") {
                        model.runLocalFSRSCalibration()
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }

                if let calMsg = model.calibrationMessage {
                    Text(calMsg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    let isHalved = model.reviewPreferences.srsDailyCapHalvedOnDay == ReviewLoadForecaster.dayKey(for: Date())
                    Button(isHalved ? "取消今日减半" : "今日上限减半") {
                        model.toggleHalfDailyCapToday()
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)

                    let isVacation = model.reviewPreferences.srsVacationUntil != nil
                    Button(isVacation ? "结束假期顺延" : "假期顺延 2 天") {
                        model.toggleVacationDeferral(days: 2)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)

                    Spacer()

                    Button(model.reviewPreferences.speechAccent.titleZh) {
                        model.toggleSpeechAccent()
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)

                    Button(model.reviewPreferences.speechSlowMode ? "0.8× 慢速" : "1.0× 常速") {
                        model.toggleSpeechSlowMode()
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)
                }

                if !model.sevenDayForecast.isEmpty {
                    HStack(spacing: 6) {
                        Text("未来 7 天到期：")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(model.sevenDayForecast) { day in
                            GlassStatusBadge(
                                text: "\(day.dayString.suffix(5)) \(day.isDeferredByVacation ? "休" : "\(day.dueCount)")",
                                tone: .neutral,
                                monospaced: true
                            )
                        }
                    }
                }

                if let speechNotice = model.speechNotice {
                    GlassNoticeBanner(speechNotice, tone: .neutral, icon: "speaker.wave.2")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func leechRescueCard(card: ReviewCard) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    GlassStatusBadge(text: "顽固卡重塑", tone: .warning)
                    Text(card.promptPayload.answerText)
                        .font(.headline)
                    Spacer()
                }
                Text("这张表达已反复遗忘，暂停机械重复，选择一种更有效的方式：")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button("换场景例句重出题") {
                        model.handleLeechAction(.regenerateExample)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)

                    Button("拆分核心搭配") {
                        model.handleLeechAction(.splitCollocation)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)

                    Button("暂停 / 归档") {
                        model.handleLeechAction(.pauseCard)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var diagnosisSection: some View {
        VStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
            GlassSectionHeader("读写诊断", subtitle: "只用本机未隐藏记录，打开这里不会调用模型")

            stubbornCard
            unusedCard
            portraitCard
        }
    }

    private var stubbornCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("查了仍写错")
                        .font(.headline)
                    Spacer()
                    GlassStatusBadge(text: "\(model.diagnosis.stubbornBlindSpots.count) 条", tone: .warning, monospaced: true)
                }
                if model.diagnosis.stubbornBlindSpots.isEmpty {
                    emptyHint(stubbornEmptyText)
                } else {
                    ForEach(model.diagnosis.stubbornBlindSpots) { spot in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(spot.normalizedQuery)
                                    .font(.body.weight(.semibold))
                                Spacer()
                                GlassStatusBadge(text: "\(spot.lookupCount) 次", tone: .warning, monospaced: true)
                                GlassStatusBadge(text: spot.errorCategory.titleZh, tone: .neutral)
                            }
                            Text("最近查询 \(HistoryPresentation.shortTimestamp(spot.lastSeenAt))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if let sample = spot.sampleContexts.first {
                                Text(historyText.show(sample))
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                            HStack(spacing: 8) {
                                Button("查看对应记录") { model.jumpToBlindSpot(spot) }
                                Button("现在练一道") { model.startPracticeFromBlindSpot(spot) }
                                Button("加入温习计划") { model.enqueueBlindSpot(spot) }
                            }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var unusedCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("被动认识但写不出")
                        .font(.headline)
                    Spacer()
                    GlassStatusBadge(text: "\(model.diagnosis.unusedExpressions.count) 条", tone: .neutral, monospaced: true)
                }
                if model.diagnosis.unusedExpressions.isEmpty {
                    emptyHint(unusedEmptyText)
                } else {
                    ForEach(model.diagnosis.unusedExpressions) { expression in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(historyText.show(expression.expressionText))
                                .font(.body.weight(.semibold))
                            Text(expression.meaningOrTranslation)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            if let app = expression.sourceAppName, !app.isEmpty {
                                Text("来源场景：\(app)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if let context = expression.sourceContext, !context.isEmpty {
                                Text(historyText.show(context))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            HStack(spacing: 8) {
                                Button("查看素材本") { model.jumpToUnusedExpression(expression) }
                                Button("现在练一道") { model.startPracticeFromExpression(expression) }
                                Button("加入温习计划") { model.enqueueExpression(expression) }
                            }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var portraitCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("场景画像")
                    .font(.headline)
                if model.diagnosis.appPortraits.isEmpty {
                    emptyHint("样本还不够。先在不同应用里留下几次查词和带错因的润色，这里才会比较场景差异。")
                } else {
                    ForEach(model.diagnosis.appPortraits) { portrait in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(portrait.appName)
                                .font(.body.weight(.semibold))
                            if portrait.readingInsufficient {
                                emptyHint("阅读侧样本还不够，暂不给出这个应用的高频查询。")
                            } else {
                                Text("阅读卡点：\(portrait.topLookupQueries.joined(separator: "、"))")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            if portrait.writingInsufficient {
                                emptyHint("写作侧样本还不够，暂不给出这个应用的错因排行。")
                            } else {
                                Text("写作错因：\(portrait.topErrorCategories.map(\.titleZh).joined(separator: "、"))")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            Button("查看对应记录") { model.jumpToPortrait(portrait) }
                                .buttonStyle(.glass)
                                .controlSize(.small)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var weeklyNoteSection: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("本周诊断小结")
                        .font(.headline)
                    Spacer()
                    Button(model.isGeneratingWeeklyNote ? "正在生成…" : "生成本周诊断小结") {
                        model.generateWeeklyDiagnosisNote()
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .disabled(model.isGeneratingWeeklyNote)
                }
                Text("只有点击后才会请求一次模型。失败时，上面的本地三类洞见仍可查看。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let note = model.weeklyNote {
                    Text(note.summaryZh)
                        .font(.body)
                        .textSelection(.enabled)
                    ForEach(note.focusItems, id: \.self) { item in
                        Text("• \(item)")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    if let at = model.weeklyNoteAt {
                        Text("生成于 \(HistoryPresentation.shortTimestamp(at))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let error = model.weeklyNoteError {
                    GlassNoticeBanner(error, tone: .warning, icon: "exclamationmark.circle")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var practiceEmptySection: some View {
        Group {
            if model.practiceSession == nil && !hasPracticeMaterial {
                GlassCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("还没有可出题的工作语料")
                            .font(.headline)
                        Text("先去素材本收藏一条表达，或完成一次带错因的润色。练习只用你自己的工作原句，不会拿通用题库充数。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var hasPracticeMaterial: Bool {
        !model.diagnosisInputs.savedExpressions.isEmpty
            || model.diagnosisInputs.knowledgeEntries.contains { $0.point.resolvedErrorCategory != nil }
    }

    private func practiceCard(_ session: ReviewPracticeSession) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(session.item.cardType.titleZh)
                        .font(.headline)
                    Spacer()
                    GlassStatusBadge(
                        text: session.cardID == nil ? "一次练习" : "今日温习",
                        tone: .neutral
                    )
                }
                if session.item.status == .unavailable {
                    emptyHint(session.item.unavailableReason ?? "这道题暂时出不来，请换一条语料。")
                } else {
                    Text(historyText.show(session.item.promptText))
                        .font(.body)
                        .textSelection(.enabled)
                    if session.item.cardType == .cloze, !session.revealed {
                        Text(
                            ClozeProgressiveEngine.hintText(
                                answer: session.item.answerText,
                                level: model.clozeRevealLevel,
                                revealedLetterCount: model.clozeRevealedLetters,
                                intentZh: session.item.hintZh
                            )
                        )
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    } else if !session.item.hintZh.isEmpty {
                        Text(session.item.hintZh)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    TextField("写下你的答案", text: Binding(
                        get: { model.practiceSession?.userAnswer ?? "" },
                        set: { next in
                            model.practiceSession?.userAnswer = next
                        }
                    ))
                    .textFieldStyle(.roundedBorder)

                    if !session.distractors.isEmpty {
                        Text("干扰项：\(session.distractors.joined(separator: " · "))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 8) {
                        if !session.revealed {
                            Button("提交并看参考答案") { model.submitPracticeAnswer() }
                            if session.item.cardType == .cloze {
                                Button("渐进提示") { model.advanceClozeHint() }
                                    .buttonStyle(.glass)
                            }
                        }
                        Button {
                            model.speakOffline(session.item.answerText)
                        } label: {
                            Label("朗读", systemImage: "speaker.wave.2")
                        }
                        .buttonStyle(.glass)
                        .keyboardShortcut("r", modifiers: [])
                        .accessibilityLabel("离线朗读参考表达")
                        if session.item.cardType == .cloze {
                            Button("生成干扰项") { model.requestPracticeDistractors() }
                                .disabled(session.isRequestingAssist)
                        }
                        if session.revealed {
                            Button("请点评这句") { model.requestPracticeComment() }
                                .disabled(session.isRequestingAssist)
                        }
                        Button("离开这次练习") { model.leavePracticeSession() }
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)

                    if session.revealed {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("参考答案")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(historyText.show(session.item.answerText))
                                .font(.body)
                                .textSelection(.enabled)
                            if let contrast = session.item.contrastText, !contrast.isEmpty {
                                Text("当年润色稿")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text(historyText.show(contrast))
                                    .font(.callout)
                                    .textSelection(.enabled)
                            }
                            if let rationale = session.item.rationaleZh, !rationale.isEmpty {
                                Text(rationale)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            if let comment = session.comment {
                                Text(comment)
                                    .font(.callout)
                            }
                        }
                        if session.cardID != nil {
                            ratingButtons
                        } else {
                            Text("这次是一次本地练习，不会写入温习评价。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let error = session.assistError {
                        GlassNoticeBanner(error, tone: .warning, icon: "exclamationmark.circle")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var ratingButtons: some View {
        HStack(spacing: 8) {
            ForEach(model.reviewPreferences.reviewRatingMode.allowedRatings, id: \.self) { rating in
                Button(rating.titleZh) {
                    model.submitReviewRating(rating)
                }
            }
        }
        .buttonStyle(.glass)
        .controlSize(.small)
    }

    private var reviewQueueSection: some View {
        VStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
            GlassSectionHeader("今日温习", subtitle: "只有你点过「加入温习计划」的内容才会出现在这里")
            if model.reviewQueue.recommended.isEmpty {
                GlassCard {
                    Text("今天没有到期的温习卡。可以先从诊断或素材本练一道，也可以稍后再来。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ForEach(model.reviewQueue.recommended) { card in
                    GlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(card.cardType.titleZh)
                                    .font(.headline)
                                Spacer()
                                GlassStatusBadge(text: card.sourceKind.titleZh, tone: .neutral)
                            }
                            Text(historyText.show(card.promptPayload.promptText))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                            HStack(spacing: 8) {
                                Button("开始这张卡") { model.startReviewCard(card) }
                                Button("移出计划") { model.removeReviewCard(id: card.id) }
                                Button("查看作答历史") { model.loadReviewLogs(cardID: card.id) }
                            }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            if model.reviewQueue.overflowCount > 0 {
                GlassCard {
                    Text("还有 \(model.reviewQueue.overflowCount) 张待温习，今天先到这里。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if !model.selectedReviewLogs.isEmpty || !model.removedReviewCards.isEmpty {
                GlassCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("作答历史")
                            .font(.headline)
                        ForEach(model.selectedReviewLogs) { log in
                            Text("\(HistoryPresentation.shortTimestamp(log.reviewedAt)) · \(log.rating.titleZh)")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(model.removedReviewCards) { card in
                            Button("重新加入计划") { model.rejoinReviewCard(card) }
                                .buttonStyle(.glass)
                                .controlSize(.small)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var stubbornEmptyText: String {
        if model.diagnosisInputs.lookupSignals.isEmpty || model.diagnosisInputs.knowledgeEntries.isEmpty {
            return "样本还不够。同一词至少查过两次，并且写作错因里出现过相关原文或推荐表达后，这里才会列出顽固盲区。"
        }
        return "目前没有查过仍写错的重叠项。"
    }

    private var unusedEmptyText: String {
        if model.diagnosisInputs.savedExpressions.isEmpty {
            return "样本还不够。先把读到的地道表达存进素材本，这里才会判断哪些还没写进草稿。"
        }
        return "目前收藏的表达都已在未隐藏润色原文里出现过。"
    }

    private func emptyHint(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
