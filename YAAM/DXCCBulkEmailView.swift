import SwiftUI

nonisolated struct DXCCBulkEmailRecipient: Identifiable, Sendable {
    let callsign: String
    let qsos: [QSORecordModel]
    let name: String
    let email: String
    var id: String { callsign }
}

nonisolated func makeUnconfirmedDXCCRecipients(records: [QSORecordModel]) -> [DXCCBulkEmailRecipient] {
    let opportunityIndex = ConfirmationOpportunityIndex(records: records)
    let grouped = Dictionary(grouping: records.filter {
        guard !$0["CALL"].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let opportunity = opportunityIndex.opportunity(for: $0.id) else { return false }
        // Match the Unconfirmed DXCC cards, which are country-band opportunities.
        // A confirmed contact for the same country on another band must not hide this operator.
        return opportunity.addsCountryBandCredit
    }) {
        $0["CALL"].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }
    return grouped.map { callsign, qsos in
        let email = qsos.map { $0["EMAIL"].trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: QRZIncomingBulkMail.isUsableEmail) ?? ""
        let name = qsos.map { $0["NAME"].trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? callsign
        let sortedQSOs = qsos.sorted { ($0["QSO_DATE"] + $0["TIME_ON"]) < ($1["QSO_DATE"] + $1["TIME_ON"]) }
        return DXCCBulkEmailRecipient(callsign: callsign, qsos: sortedQSOs, name: name, email: email)
    }.sorted { $0.callsign.localizedStandardCompare($1.callsign) == .orderedAscending }
}

struct DXCCBulkEmailBatch: Identifiable {
    let id = UUID()
    let profileID: UUID?
    let recipients: [DXCCBulkEmailRecipient]
}

private enum DXCCBulkDelivery: Equatable {
    case ready
    case sending
    case sent
    case failed(String)
}

private struct DXCCBulkRecipientDraft: Identifiable {
    let recipient: DXCCBulkEmailRecipient
    var name: String
    var email: String
    var delivery: DXCCBulkDelivery = .ready
    var id: String { recipient.id }
}

struct DXCCBulkEmailView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    private let profileID: UUID?
    @State private var recipients: [DXCCBulkRecipientDraft]
    @State private var previewCallsign: String
    @State private var autoFollowUp = true
    @State private var includePreviouslyEmailed = false
    @State private var isSending = false
    @State private var isLookingUpEmails = false
    @State private var lookupProgress = ""
    @State private var stopAfterCurrent = false
    @State private var showSendConfirmation = false
    @State private var notice = ""
    @State private var completed = 0
    @State private var total = 0

    init(profileID: UUID?, recipients: [DXCCBulkEmailRecipient]) {
        self.profileID = profileID
        _recipients = State(initialValue: recipients.map {
            DXCCBulkRecipientDraft(recipient: $0, name: $0.name, email: $0.email)
        })
        _previewCallsign = State(initialValue: recipients.first?.callsign ?? "")
    }

    private var myCallsign: String {
        let call = appState.currentStationCallsign.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return call == "DEFAULT" ? "" : call
    }

    private var canAutomaticallyFollowUp: Bool {
        recipients.allSatisfy { draft in
            !draft.recipient.qsos.isEmpty && draft.recipient.qsos.allSatisfy {
                !QSOIdentity.exactKey(fields: $0.fields).isEmpty
            }
        }
    }

    private var previewRecipient: DXCCBulkRecipientDraft? {
        recipients.first { $0.id == previewCallsign } ?? recipients.first
    }

    private var previouslyEmailedCount: Int {
        recipients.filter { previousEmail(for: $0.id) != nil }.count
    }

    private var missingEmailCount: Int {
        recipients.filter { !QRZIncomingBulkMail.isUsableEmail($0.email) }.count
    }

    private var readyCount: Int {
        recipients.filter {
            $0.delivery != .sent && QRZIncomingBulkMail.isUsableEmail($0.email)
                && (includePreviouslyEmailed || previousEmail(for: $0.id) == nil)
        }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Email operators for new DXCC entities", systemImage: "envelope.stack.fill")
                        .font(.title3.bold())
                    Text("One personalized email per callsign, based on unconfirmed country-and-band opportunities in your log.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                Text("\(recipients.count) operators · \(recipients.count - missingEmailCount) addresses found")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.bottom, 10)

            Toggle("Automatically follow up every week until confirmed", isOn: $autoFollowUp)
                .disabled(!canAutomaticallyFollowUp || isSending)
            Text(autoFollowUp
                 ? "LoTW and QRZ are checked before each reminder. Automatic reminders run while YAAM is open."
                 : "No weekly reminders will be scheduled for this batch.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 3)
            if !canAutomaticallyFollowUp {
                Text("Some contacts lack an exact QSO date/time, so weekly reminders cannot be tracked for this batch.")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.top, 2)
            }

            Divider().padding(.vertical, 10)

            HSplitView {
                recipientList
                    .frame(minWidth: 285, idealWidth: 330, maxWidth: 390)
                previewPane
                    .frame(minWidth: 360, maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider().padding(.top, 10)
            footer
        }
        .padding(16)
        .frame(minWidth: 760, idealWidth: 980, minHeight: 560, idealHeight: 720)
        .resizablePresentation(minWidth: 760, minHeight: 500)
        .interactiveDismissDisabled(isSending || isLookingUpEmails)
        .confirmationDialog("Send separate personalized emails?", isPresented: $showSendConfirmation) {
            Button("Send \(readyCount) emails") { startSending() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("YAAM will send one separate message to each ready callsign using your configured SMTP account. Review the recipients and preview first.")
        }
        .onAppear {
            if !canAutomaticallyFollowUp { autoFollowUp = false }
        }
        .onChange(of: appState.activeStationProfileID) { _, _ in
            stopAfterCurrent = true
            notice = "Station changed. Close this batch and reopen it for the active station."
        }
    }

    private var recipientList: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Recipients").font(.headline)
                Spacer()
                if missingEmailCount > 0 {
                    Button {
                        lookupMissingEmails()
                    } label: {
                        if isLookingUpEmails { ProgressView().controlSize(.small) }
                        else { Label("Find missing", systemImage: "magnifyingglass") }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .disabled(isSending || isLookingUpEmails)
                }
            }
            if previouslyEmailedCount > 0 {
                Toggle("Include \(previouslyEmailedCount) already emailed", isOn: $includePreviouslyEmailed)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .disabled(isSending)
            }
            if !lookupProgress.isEmpty {
                Text(lookupProgress).font(.caption2).foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVStack(spacing: 7) {
                    ForEach($recipients) { $draft in
                        recipientRow($draft)
                    }
                }
            }
        }
    }

    private func recipientRow(_ draft: Binding<DXCCBulkRecipientDraft>) -> some View {
        let value = draft.wrappedValue
        let previous = previousEmail(for: value.id)
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Button { previewCallsign = value.id } label: {
                    Text(value.id).font(.subheadline.bold().monospaced())
                }
                .buttonStyle(.plain)
                .foregroundStyle(previewCallsign == value.id ? .blue : .primary)
                Spacer()
                Text("\(value.recipient.qsos.count) QSO\(value.recipient.qsos.count == 1 ? "" : "s")")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            TextField("Email address", text: draft.email)
                .textFieldStyle(.roundedBorder)
                .disabled(isSending)
            TextField("Operator name", text: draft.name)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
                .disabled(isSending)
            if let previous {
                Text("Last DXCC email: \(previous.date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption2).foregroundStyle(.orange)
            }
            switch value.delivery {
            case .ready:
                if !QRZIncomingBulkMail.isUsableEmail(value.email) {
                    Text("Email address needed").font(.caption2).foregroundStyle(.orange)
                }
            case .sending: Text("Sending…").font(.caption2).foregroundStyle(.blue)
            case .sent: Text("Sent successfully").font(.caption2).foregroundStyle(.green)
            case .failed(let error): Text("Failed: \(error)").font(.caption2).foregroundStyle(.red)
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(previewCallsign == value.id ? Color.blue.opacity(0.09) : Color.secondary.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 9))
    }

    private var previewPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Personalized preview").font(.headline)
                Spacer()
                if let previewRecipient {
                    Text(previewRecipient.id).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
            }
            if let recipient = previewRecipient {
                let message = message(for: recipient)
                Text("To: \(recipient.email.isEmpty ? "Email needed" : recipient.email)")
                    .font(.caption)
                    .foregroundStyle(QRZIncomingBulkMail.isUsableEmail(recipient.email) ? Color.secondary : Color.orange)
                Text(message.subject).font(.subheadline.bold()).textSelection(.enabled)
                ScrollView {
                    Text(message.body)
                        .font(.system(.body, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(9)
                }
                .frame(maxHeight: .infinity)
                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
            } else {
                ContentUnavailableView("No unconfirmed operators", systemImage: "envelope")
                    .frame(maxHeight: .infinity)
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !appState.isSMTPConfigured {
                Text("Configure SMTP in Settings → Email before sending.")
                    .font(.caption).foregroundStyle(.orange)
            }
            if !notice.isEmpty {
                Text(notice).font(.caption).foregroundStyle(notice.hasPrefix("Error") ? .red : .secondary)
                    .lineLimit(2)
            }
            HStack(spacing: 9) {
                Text("\(readyCount) ready · \(missingEmailCount) missing email")
                    .font(.caption.weight(.medium))
                if isSending {
                    ProgressView(value: Double(completed), total: Double(max(total, 1))).frame(width: 130)
                    Text("\(completed)/\(total)").font(.caption.monospacedDigit())
                    Button("Stop after current") { stopAfterCurrent = true }
                        .disabled(stopAfterCurrent)
                }
                Spacer()
                Button("Close") { dismiss() }.disabled(isSending || isLookingUpEmails)
                Button("Send \(readyCount) personalized emails") { showSendConfirmation = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(isSending || isLookingUpEmails || readyCount == 0 || myCallsign.isEmpty
                              || !appState.isSMTPConfigured || appState.activeStationProfileID != profileID)
            }
        }
        .padding(.top, 9)
    }

    private func message(for recipient: DXCCBulkRecipientDraft) -> (subject: String, body: String) {
        DXCCConfirmationEmail.message(
            callsign: recipient.id,
            greeting: appState.resolveFirstName(for: recipient.id, explicitName: recipient.name),
            station: myCallsign,
            qsos: recipient.recipient.qsos.filter { !$0.isConfirmed },
            coverage: appState.confirmationOpportunityIndex.countryBandCoverage,
            includesWeeklyFollowUp: autoFollowUp && canAutomaticallyFollowUp
        )
    }

    private func previousEmail(for callsign: String) -> EmailHistoryEntry? {
        appState.emailHistory.first {
            $0.callsign.caseInsensitiveCompare(callsign) == .orderedSame
                && $0.kind == DXCCConfirmationEmail.historyKind && $0.status == "Sent"
        }
    }

    private func lookupMissingEmails() {
        guard !isLookingUpEmails else { return }
        isLookingUpEmails = true
        Task { @MainActor in
            defer { isLookingUpEmails = false; lookupProgress = "" }
            let candidates = recipients.indices.filter {
                !QRZIncomingBulkMail.isUsableEmail(recipients[$0].email)
            }
            for (position, index) in candidates.enumerated() {
                guard !Task.isCancelled else { break }
                lookupProgress = "Looking up \(position + 1) of \(candidates.count): \(recipients[index].id)"
                if let email = await appState.fetchAndStoreQRZEmail(for: recipients[index].id),
                   QRZIncomingBulkMail.isUsableEmail(email) {
                    recipients[index].email = email
                }
            }
        }
    }

    private func startSending() {
        guard !isSending, appState.isSMTPConfigured, !myCallsign.isEmpty,
              appState.activeStationProfileID == profileID else { return }
        let candidates = recipients.indices.filter {
            recipients[$0].delivery != .sent
                && QRZIncomingBulkMail.isUsableEmail(recipients[$0].email)
                && (includePreviouslyEmailed || previousEmail(for: recipients[$0].id) == nil)
        }
        guard !candidates.isEmpty else { notice = "Error: No recipients are ready."; return }

        isSending = true
        stopAfterCurrent = false
        completed = 0
        total = candidates.count
        notice = "Sending one separate email per operator…"
        Task { @MainActor in
            var sent = 0
            var failed = 0
            var skipped = 0
            for index in candidates {
                guard !stopAfterCurrent, appState.activeStationProfileID == profileID else { break }
                let draft = recipients[index]
                if !includePreviouslyEmailed && previousEmail(for: draft.id) != nil {
                    skipped += 1
                    completed += 1
                    continue
                }
                let pendingQSOs = draft.recipient.qsos.filter { !$0.isConfirmed }
                guard !pendingQSOs.isEmpty else {
                    recipients[index].delivery = .sent
                    completed += 1
                    continue
                }
                let currentDraft = draft
                let message = message(for: currentDraft)
                recipients[index].delivery = .sending
                let result: (Bool, String) = await withCheckedContinuation { continuation in
                    appState.sendEmail(
                        to: draft.email.trimmingCharacters(in: .whitespacesAndNewlines),
                        subject: message.subject,
                        body: message.body,
                        callsign: draft.id,
                        historyKind: DXCCConfirmationEmail.historyKind,
                        playSound: false
                    ) { success, response in
                        continuation.resume(returning: (success, response))
                    }
                }
                if result.0 {
                    recipients[index].delivery = .sent
                    sent += 1
                    if autoFollowUp && canAutomaticallyFollowUp {
                        DXCCConfirmationFollowUpScheduler.schedule(
                            profileID: profileID,
                            callsign: draft.id,
                            email: draft.email,
                            station: myCallsign,
                            qsos: pendingQSOs,
                            subject: message.subject,
                            body: message.body
                        )
                    }
                    if result.1.hasPrefix("HISTORY SAVE FAILED") { notice = result.1 }
                } else {
                    recipients[index].delivery = .failed(result.1)
                    failed += 1
                }
                completed += 1
                if completed < total { try? await Task.sleep(for: .seconds(1)) }
            }
            isSending = false
            appState.playActivitySound(failed == 0 ? .success : .failure)
            if !notice.hasPrefix("HISTORY SAVE FAILED") {
                notice = "\(sent) sent · \(failed) failed · \(skipped) already emailed\(stopAfterCurrent ? " · stopped after the current message" : ""). Review the results before closing."
            }
        }
    }
}
