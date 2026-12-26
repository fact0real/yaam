//
//  MailAndSettingsViews.swift
//  YAAM
//
//  Created by EP2AES on 8/8/26.
//

import SwiftUI
import AppKit

// MARK: - Email Composer Sheet
struct EmailComposerView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var appState: AppState
    
    @State private var selectedTemplate: String = "QSL Card Request"
    @State private var emailSubject: String = ""
    @State private var emailBody: String = ""
    @State private var isSending: Bool = false
    @State private var weeklyDXCCFollowUpEnabled = true
    @State private var hasActiveDXCCFollowUp = false
    @State private var cardPreviewURL: URL?
    @State private var cardStationProfileID: UUID?
    @State private var cardAttachmentData: Data?
    @State private var cardAttachmentName: String?
    @State private var cardAttachmentError: String?
    @AppStorage("qslCardDeliveryEmailSubject") private var qslCardDeliveryEmailSubject = "QSL Card for our QSO - {CALLSIGN} de {MY_CALL}"
    @AppStorage("qslCardDeliveryEmailBody") private var qslCardDeliveryEmailBody = """
Hello {NAME},

It was a genuine pleasure to meet you on the air. I have attached my QSL card for our recorded contact.{QSO_DETAILS}

Thank you for the QSO. This card was prepared with YAAM.

Warm 73,
{MY_CALL}
"""
    
    // Debugger States
    @State private var showDebugLog: Bool = false
    @State private var smtpDebugOutput: String = ""
    
    let templates = ["QSL Card Request", "Sked Request", "LoTW/QRZ Confirmation", DXCCConfirmationEmail.templateName, "QRZ Rank Congratulations & QSL", "QRZ Incoming Details", "QSL Card Delivery"]
    
    // DIRECT RESOLVER: Always prioritize the exact clicked row record!
    private var currentQSO: QSORecordModel? {
        if let exactQSO = appState.selectedEmailQSO {
            return exactQSO
        }
        
        let targetCall = appState.selectedEmailCallsign.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !targetCall.isEmpty else { return nil }
        
        return appState.qsoRecords.first(where: {
            $0["CALL"].trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == targetCall &&
            (appState.selectedEmailAddress.isEmpty || $0["EMAIL"] == appState.selectedEmailAddress)
        }) ?? appState.qsoRecords.first(where: {
            $0["CALL"].trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == targetCall
        })
    }

    private var unconfirmedQSOsForRequest: [QSORecordModel] {
        if !appState.selectedEmailUnconfirmedQSOs.isEmpty {
            return appState.selectedEmailUnconfirmedQSOs
        }

        let targetCall = appState.selectedEmailCallsign.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !targetCall.isEmpty else { return [] }

        return appState.qsoRecords.filter {
            $0["CALL"].trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == targetCall &&
            !$0.isConfirmed
        }
    }

    private var isIncomingDetailsDraft: Bool {
        selectedTemplate == "QRZ Incoming Details"
    }

    private var hasUsableRecipient: Bool {
        let address = appState.selectedEmailAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = address.split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".")
    }

    private var isLookingUpIncomingRecipient: Bool {
        isIncomingDetailsDraft && appState.incomingEmailLookupCallsign == appState.selectedEmailCallsign
    }
    
    // Strict Callsign Resolver for My Station
    private var resolvedMyCallsign: String {
        let active = appState.currentStationCallsign
        if !active.isEmpty && active != "DEFAULT" { return active }

        if let recCall = appState.qsoRecords.first(where: {
            let c = $0["STATION_CALLSIGN"].trimmingCharacters(in: .whitespaces)
            return !c.isEmpty && !c.contains("@")
        })?["STATION_CALLSIGN"] {
            return recCall.uppercased()
        }

        if let recOp = appState.qsoRecords.first(where: {
            let o = $0["OPERATOR"].trimmingCharacters(in: .whitespaces)
            return !o.isEmpty && !o.contains("@")
        })?["OPERATOR"] {
            return recOp.uppercased()
        }

        return "NOCALL"
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(isIncomingDetailsDraft ? "Request Missing QSO Details" : "Send Email to \(appState.selectedEmailCallsign)")
                        .font(.headline)
                    if isIncomingDetailsDraft, let incoming = appState.selectedEmailIncomingRequest {
                        Text("\(incoming.callsign) · QSO \(incoming.qsoDate.isEmpty ? "date not reported" : incoming.qsoDate)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                Picker("Template:", selection: $selectedTemplate) {
                    ForEach(templates, id: \.self) { tmpl in
                        Text(tmpl).tag(tmpl)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 250)
                .onChange(of: selectedTemplate) { _, newValue in
                    loadTemplate(newValue)
                }
            }

            HStack(spacing: 8) {
                Text("To:")
                    .fontWeight(.bold)

                TextField("operator@example.com", text: $appState.selectedEmailAddress)
                    .textFieldStyle(.roundedBorder)

                if isIncomingDetailsDraft {
                    Button {
                        openQRZProfile()
                    } label: {
                        Image(systemName: "safari")
                    }
                    .buttonStyle(.bordered)
                    .help("Open \(appState.selectedEmailCallsign) on QRZ.com")
                }
                
                // Show exact clicked QSO details badge
                if let qso = currentQSO {
                    HStack(spacing: 4) {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.caption2)
                        Text("\(qso["BAND"]) / \(qso["MODE"])")
                            .font(.caption2)
                            .fontWeight(.bold)
                    }
                    .foregroundColor(.blue)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.blue.opacity(0.12))
                    .cornerRadius(4)
                }
            }

            if isIncomingDetailsDraft {
                HStack(spacing: 8) {
                    if isLookingUpIncomingRecipient {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: hasUsableRecipient ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(hasUsableRecipient ? .green : .orange)
                    }
                    Text(appState.incomingEmailDraftNotice)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("Draft · Not sent")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.blue)
                }
                .padding(10)
                .background(Color.blue.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.blue.opacity(0.16)))
            }
            
            if selectedTemplate == DXCCConfirmationEmail.templateName {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Automatically follow up every week until confirmed", isOn: $weeklyDXCCFollowUpEnabled)
                        .font(.callout.weight(.medium))
                        .disabled(!canScheduleDXCCFollowUp)
                        .onChange(of: weeklyDXCCFollowUpEnabled) { _, _ in loadTemplate(selectedTemplate) }
                    Text("YAAM checks LoTW and QRZ before each reminder. Reminders are sent while YAAM is open; they stop when the QSO is confirmed or removed from your log.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !canScheduleDXCCFollowUp {
                        Text("An exact QSO date and time are needed to track this follow-up.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    if hasActiveDXCCFollowUp {
                        Button("Stop scheduled reminders", role: .destructive) {
                            DXCCConfirmationFollowUpScheduler.cancel(
                                profileID: appState.activeStationProfileID,
                                qsos: unconfirmedQSOsForRequest
                            )
                            hasActiveDXCCFollowUp = false
                            weeklyDXCCFollowUpEnabled = false
                            loadTemplate(selectedTemplate)
                        }
                        .font(.caption)
                    }
                }
                .padding(9)
                .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
            }

            Divider()
            
            TextField("Subject", text: $emailSubject)
                .textFieldStyle(.roundedBorder)
            
            if showDebugLog {
                VStack(alignment: .leading) {
                    Text("SMTP Connection Log:")
                        .font(.caption)
                        .bold()
                        .foregroundColor(.red)
                    TextEditor(text: $smtpDebugOutput)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.green)
                        .background(Color.black.opacity(0.8))
                        .frame(minHeight: 160)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.red, lineWidth: 1))
                }
            } else {
                TextEditor(text: $emailBody)
                    .font(.system(.body, design: .monospaced))
                    .frame(minHeight: 160)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.3), lineWidth: 1))
            }
            
            if QSLMailPolicy.requiresCard(template: selectedTemplate) {
                HStack {
                    Label(cardAttachmentName ?? "QSL card unavailable", systemImage: "paperclip")
                        .font(.caption)
                    Spacer()
                    if let cardPreviewURL {
                        Button("Preview PDF") { NSWorkspace.shared.open(cardPreviewURL) }
                    } else {
                        Button("Retry PDF") { prepareCardAttachment(template: selectedTemplate) }
                    }
                }
                if let cardAttachmentError {
                    Text(cardAttachmentError).font(.caption).foregroundStyle(.red)
                }
            }

            HStack {
                if isSending {
                    ProgressView()
                        .scaleEffect(0.6)
                    Text("Authenticating & Sending...")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                
                Spacer()
                
                Button("Cancel") {
                    resetDraftContext()
                    dismiss()
                }
                .disabled(isSending)
                
                Button(action: sendMail) {
                    HStack {
                        Image(systemName: "paperplane.fill")
                        Text(showDebugLog ? "Retry Sending" : "Send Email")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
                .disabled(
                    isSending ||
                    (QSLMailPolicy.requiresCard(template: selectedTemplate) && cardAttachmentData == nil) ||
                    !hasUsableRecipient ||
                    emailSubject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                    emailBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
            }
        }
        .padding(20)
        .frame(
            minWidth: 580,
            idealWidth: 760,
            maxWidth: .infinity,
            minHeight: 430,
            idealHeight: showDebugLog ? 620 : (isIncomingDetailsDraft ? 560 : 500),
            maxHeight: .infinity
        )
        .resizablePresentation(minWidth: 580, minHeight: 430)
        .onAppear {
            if let requestedTemplate = appState.selectedEmailTemplate, templates.contains(requestedTemplate) {
                selectedTemplate = requestedTemplate
            } else if let qso = currentQSO, qso.isConfirmed {
                selectedTemplate = "QSL Card Delivery"
            }
            if selectedTemplate == DXCCConfirmationEmail.templateName {
                hasActiveDXCCFollowUp = DXCCConfirmationFollowUpScheduler.hasSchedule(
                    profileID: appState.activeStationProfileID, qsos: unconfirmedQSOsForRequest
                )
                weeklyDXCCFollowUpEnabled = hasActiveDXCCFollowUp || canScheduleDXCCFollowUp
            }
            loadTemplate(selectedTemplate)
        }
        .onChange(of: appState.selectedEmailCallsign) { _, _ in
            loadTemplate(selectedTemplate)
        }
        .onDisappear {
            if let cardPreviewURL { try? FileManager.default.removeItem(at: cardPreviewURL) }
            resetDraftContext()
        }
    }

    private var canScheduleDXCCFollowUp: Bool {
        !unconfirmedQSOsForRequest.isEmpty && unconfirmedQSOsForRequest.allSatisfy {
            !QSOIdentity.exactKey(fields: $0.fields).isEmpty
        }
    }
    
    // MARK: - Template Engine with Exact QSO Details Extractor
    private func loadTemplate(_ template: String) {
        prepareCardAttachment(template: template)
        let myCall = resolvedMyCallsign
        let targetCall = appState.selectedEmailCallsign
        let requestQSOs = unconfirmedQSOsForRequest

        if template == DXCCConfirmationEmail.templateName {
            let message = DXCCConfirmationEmail.message(
                callsign: targetCall,
                greeting: appState.resolveFirstName(for: targetCall, explicitName: requestQSOs.first?["NAME"]),
                station: myCall,
                qsos: requestQSOs,
                coverage: appState.confirmationOpportunityIndex.countryBandCoverage,
                includesWeeklyFollowUp: weeklyDXCCFollowUpEnabled
            )
            emailSubject = message.subject
            emailBody = message.body
            return
        }

        if !requestQSOs.isEmpty && (template == "QSL Card Request" || template == "LoTW/QRZ Confirmation") {
            let message = appState.confirmationRequestMessage(callsign: targetCall, templateName: template, qsos: requestQSOs)
            emailSubject = message.subject
            emailBody = message.body
            return
        }
        
        let qso = currentQSO
        let qsoBand = qso?["BAND"].trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let qsoMode = qso?["MODE"].trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawDate = qso?["QSO_DATE"].trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let qsoTime = qso?["TIME_ON"].trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let qsoFreq = qso?["FREQ"].trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        
        let formattedDate = formatDate(rawDate)
        let formattedTime = formatTime(qsoTime)
        
        var qsoDetailsBlock = ""
        if qso != nil {
            var items: [String] = []
            if !formattedDate.isEmpty { items.append("- Date: \(formattedDate)") }
            if !formattedTime.isEmpty { items.append("- Time: \(formattedTime) UTC") }
            if !qsoBand.isEmpty { items.append("- Band: \(qsoBand)") }
            if !qsoMode.isEmpty { items.append("- Mode: \(qsoMode)") }
            if !qsoFreq.isEmpty { items.append("- Freq: \(qsoFreq) MHz") }
            
            if !items.isEmpty {
                qsoDetailsBlock = "\n\nQSO Details:\n" + items.joined(separator: "\n")
            }
        }
        
        let bandMention = !qsoBand.isEmpty ? " on \(qsoBand)" : ""
        let bandTag = !qsoBand.isEmpty ? " (\(qsoBand))" : ""
        let greetingName = appState.resolveFirstName(for: targetCall, explicitName: qso?["NAME"])
        
        switch template {
        case "QSL Card Request":
            emailSubject = "QSL Card Request for our QSO\(bandMention) - \(myCall)"
            emailBody = """
            Hello \(greetingName),

            Thanks for the nice QSO\(bandMention). I would love to exchange QSL cards with you. Please let me know if you prefer direct or via bureau.\(qsoDetailsBlock)

            73,
            \(myCall)
            """
            
        case "Sked Request":
            let skedBands = !qsoBand.isEmpty ? qsoBand : "20m or 15m"
            emailSubject = "Sked Request - \(myCall)"
            emailBody = """
            Hi \(greetingName),

            I am trying to work your DXCC. Are you available for a sked on \(skedBands) sometime this week?

            Best 73,
            \(myCall)
            """
            
        case "LoTW/QRZ Confirmation":
            emailSubject = "LoTW/QRZ Confirmation Reminder\(bandTag) - \(myCall)"
            emailBody = """
            Hello \(greetingName),

            Just a quick reminder regarding our QSO\(bandMention):
            Could you please upload our QSO to LoTW or QRZ? It would help me a lot with my DXCC and Band awards.\(qsoDetailsBlock)

            Thank you & 73,
            \(myCall)
            """

        case "QRZ Rank Congratulations & QSL":
            let matchedRank = appState.qrzComparisonRankData.first { $0.callsign?.uppercased() == targetCall.uppercased() }
            let rankParagraph = QSLMailPolicy.rankParagraph(
                qso: QSLMailPolicy.rank(qso?["RANK_QSO"]) ?? QSLMailPolicy.rank(matchedRank?.rank_qso),
                band: QSLMailPolicy.rank(qso?["RANK_BAND"]) ?? QSLMailPolicy.rank(matchedRank?.rank_band),
                dxcc: QSLMailPolicy.rank(qso?["RANK_DXCC"]) ?? QSLMailPolicy.rank(matchedRank?.rank_countries)
            )

            let confirmationBlock: String
            if qso?.isConfirmed == true {
                confirmationBlock = "Our QSO is already confirmed, and I have attached my QSL card for you. I hope you enjoy it."
            } else {
                confirmationBlock = "When convenient, could you please confirm our QSO in QRZ Logbook and/or LoTW? I would be very grateful. I have attached my QSL card for you. I hope you enjoy it."
            }

            var qsoDetailsLines: [String] = []
            if !formattedDate.isEmpty { qsoDetailsLines.append("Date: \(formattedDate)") }
            if !formattedTime.isEmpty { qsoDetailsLines.append("Time: \(formattedTime) UTC") }
            if !qsoBand.isEmpty { qsoDetailsLines.append("Band: \(qsoBand.uppercased())") }
            if !qsoMode.isEmpty { qsoDetailsLines.append("Mode: \(qsoMode.uppercased())") }
            if !qsoFreq.isEmpty { qsoDetailsLines.append("Freq: \(qsoFreq) MHz") }

            let qsoDetailsFormatted = qsoDetailsLines.isEmpty ? "" : "QSO Details:\n" + qsoDetailsLines.joined(separator: "\n")

            let hasRanks = [qso?["RANK_QSO"], qso?["RANK_BAND"], qso?["RANK_DXCC"], matchedRank?.rank_qso, matchedRank?.rank_band, matchedRank?.rank_countries].contains { QSLMailPolicy.rank($0) != nil }
            emailSubject = QSLMailPolicy.rankSubject(hasRanks: hasRanks, bandMention: bandMention, station: myCall)

            emailBody = """
            Hi \(greetingName),
            
            Thanks for the excellent QSO\(bandMention)! It was a real pleasure catching you on the air.
            \(confirmationBlock)
            \(qsoDetailsFormatted)
            
            \(rankParagraph)
            
            Speaking of logging, your progress is a huge motivation for a personal project of mine. I keep my station log, confirmations, and award tracking in YAAM—a lightweight amateur-radio logbook software that I am developing and use every day.
            If you'd like to take a look: 
              • Overview & Features: https://ep2aes.asis.sh 
              • Source Code (GitHub): https://github.com/fact0real/yaam
            
            I would be honored to hear any feedback from an experienced operator like you—whether about YAAM or general operating advice.
            Thanks again for the contact, \(greetingName). Hope to work you on the bands again soon!
            
            Best 73, 
            \(myCall)
            """

        case "QRZ Incoming Details":
            let incoming = appState.selectedEmailIncomingRequest
            let requestedDate = incoming?.qsoDate.isEmpty == false ? incoming!.qsoDate : "the date shown in QRZ Logbook"
            let receivedNote = incoming?.requestedAt.isEmpty == false
                ? " I received the QRZ request on \(incoming!.requestedAt)."
                : ""
            emailSubject = "Could you help me recover our QSO details? - \(myCall)"
            emailBody = """
            Hello \(targetCall),

            I noticed your incoming QRZ Logbook confirmation request for our QSO on \(requestedDate).\(receivedNote) That contact may be missing from my local log or have inconsistent details. I would like to compare our actual records.

            When you have a moment, would you please confirm the exact UTC date and time, band or frequency, mode, the callsign/location you worked, and the reports we exchanged? I will compare these details with my own records before correcting or submitting anything.

            I am sorry for the extra step, and I appreciate your help. I am glad you reached out.

            Best 73,
            \(myCall)
            """
            
        case "QSL Card Delivery":
            let sentRst = qso?["RST_SENT"].trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let rcvdRst = qso?["RST_RCVD"].trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let qsoRst = [sentRst, rcvdRst].filter { !$0.isEmpty }.joined(separator: "/")
            
            var detailsBlock = ""
            if qso != nil {
                var items: [String] = []
                if !formattedDate.isEmpty { items.append("- Date: \(formattedDate)") }
                if !formattedTime.isEmpty { items.append("- Time: \(formattedTime) UTC") }
                if !qsoBand.isEmpty { items.append("- Band: \(qsoBand)") }
                if !qsoMode.isEmpty { items.append("- Mode: \(qsoMode)") }
                if !qsoFreq.isEmpty { items.append("- Freq: \(qsoFreq) MHz") }
                if !qsoRst.isEmpty { items.append("- RST (Sent/Rcvd): \(qsoRst)") }
                
                if !items.isEmpty {
                    detailsBlock = "\n\nQSO Details:\n" + items.joined(separator: "\n")
                }
            }
            
            emailSubject = applyingQSLDeliveryTokens(
                qslCardDeliveryEmailSubject,
                callsign: targetCall,
                name: greetingName,
                myCall: myCall,
                details: detailsBlock
            )
            emailBody = applyingQSLDeliveryTokens(
                qslCardDeliveryEmailBody,
                callsign: targetCall,
                name: greetingName,
                myCall: myCall,
                details: detailsBlock
            )
            if qso?.isConfirmed != true {
                emailBody = emailBody.replacingOccurrences(of: "our confirmed contact", with: "our recorded contact")
            }

        default:
            break
        }
    }

    private func applyingQSLDeliveryTokens(
        _ template: String,
        callsign: String,
        name: String,
        myCall: String,
        details: String
    ) -> String {
        template
            .replacingOccurrences(of: "{CALLSIGN}", with: callsign)
            .replacingOccurrences(of: "{NAME}", with: name)
            .replacingOccurrences(of: "{MY_CALL}", with: myCall)
            .replacingOccurrences(of: "{QSO_DETAILS}", with: details)
            .replacingOccurrences(of: "{YAAM_APP}", with: "YAAM")
    }
    
    private func formatDate(_ rawDate: String) -> String {
        guard rawDate.count == 8 else { return rawDate }
        let y = rawDate.prefix(4)
        let m = rawDate.dropFirst(4).prefix(2)
        let d = rawDate.suffix(2)
        return "\(y)-\(m)-\(d)"
    }

    private func formatTime(_ rawTime: String) -> String {
        let clean = rawTime.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = clean.filter { $0.isNumber }
        guard digits.count >= 4 else { return clean }
        let hours = digits.prefix(2)
        let minutes = digits.dropFirst(2).prefix(2)
        return "\(hours):\(minutes)"
    }
    
    private func sendMail() {
        if let previous = appState.latestEmailHistory(for: appState.selectedEmailCallsign) {
            let alert = NSAlert()
            alert.messageText = "Email Already Sent"
            alert.informativeText = """
            You already emailed \(appState.selectedEmailCallsign) on \(appState.formattedEmailHistoryDate(previous.date)).

            Previous subject:
            \(previous.subject)

            Do you still want to send another email?
            """
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Send Again")
            alert.addButton(withTitle: "Cancel")

            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }

        performSendMail()
    }

    private func performSendMail() {
        isSending = true
        showDebugLog = false
        
        let shouldAttach = QSLMailPolicy.requiresCard(template: selectedTemplate)
        let targetQSO = currentQSO
        guard !shouldAttach || (targetQSO != nil && cardAttachmentData != nil && cardStationProfileID == appState.activeStationProfileID) else {
            isSending = false
            cardAttachmentError = "A recorded QSO and a card for the active station are required. Reopen the draft after changing stations. No email was sent."
            return
        }
        let recipient = appState.selectedEmailAddress
        let subject = emailSubject
        let body = emailBody
        let incomingDetailsDraft = isIncomingDetailsDraft
        let attachmentData = shouldAttach ? cardAttachmentData : nil
        let attachmentName = shouldAttach ? cardAttachmentName : nil
        let followUpQSOs = unconfirmedQSOsForRequest
        let scheduleDXCCFollowUp = selectedTemplate == DXCCConfirmationEmail.templateName && weeklyDXCCFollowUpEnabled
        
        appState.sendEmail(
            to: recipient,
            subject: subject,
            body: body,
            attachmentData: attachmentData,
            attachmentName: attachmentName,
            callsign: appState.selectedEmailCallsign,
            historyKind: incomingDetailsDraft
                ? QRZIncomingBulkMail.historyKind
                : (selectedTemplate == DXCCConfirmationEmail.templateName ? DXCCConfirmationEmail.historyKind : nil)
        ) { success, log in
            DispatchQueue.main.async {
                self.isSending = false
                if success {
                    if scheduleDXCCFollowUp {
                        DXCCConfirmationFollowUpScheduler.schedule(
                            profileID: self.appState.activeStationProfileID,
                            callsign: self.appState.selectedEmailCallsign,
                            email: recipient,
                            station: self.resolvedMyCallsign,
                            qsos: followUpQSOs,
                            subject: subject,
                            body: body
                        )
                    }
                    if shouldAttach, let qso = targetQSO {
                        self.appState.markRecordAsQSLSent(id: qso.id, via: "E")
                    }
                    self.appState.alertTitle = "Email Sent Successfully 🚀"
                    self.appState.alertMessage = "Your email has been dispatched via SMTP."
                    self.appState.showAlert = true
                    self.resetDraftContext()
                    self.dismiss()
                } else {
                    self.smtpDebugOutput = log
                    self.showDebugLog = true
                }
            }
        }
    }

    private func prepareCardAttachment(template: String) {
        if let cardPreviewURL { try? FileManager.default.removeItem(at: cardPreviewURL) }
        cardPreviewURL = nil
        cardAttachmentData = nil
        cardAttachmentName = nil
        cardAttachmentError = nil
        cardStationProfileID = appState.activeStationProfileID
        guard QSLMailPolicy.requiresCard(template: template) else { return }
        guard let qso = currentQSO, appState.qsoRecords.contains(where: { $0.id == qso.id }) else {
            cardAttachmentError = "Select a QSO in the active station log to attach your card."
            return
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("pdf")
        do {
            let station = QSLCardStationInfo(callsign: resolvedMyCallsign, profile: appState.activeStationProfile)
            try QSLCardRenderer.exportPDF(record: qso, station: station, to: url)
            cardAttachmentData = try Data(contentsOf: url)
            cardAttachmentName = "\(QSLCardRenderer.cleanFileComponent(resolvedMyCallsign))_QSL_\(QSLCardRenderer.cleanFileComponent(qso["CALL"])).pdf"
            cardPreviewURL = url
        } catch {
            try? FileManager.default.removeItem(at: url)
            cardAttachmentError = "The card could not be generated. No email will be sent: \(error.localizedDescription)"
        }
    }

    private func openQRZProfile() {
        let callsign = appState.selectedEmailCallsign.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !callsign.isEmpty,
              let url = URL(string: "https://www.qrz.com/db/\(callsign)") else { return }
        NSWorkspace.shared.open(url)
    }

    private func resetDraftContext() {
        appState.selectedEmailQSO = nil
        appState.selectedEmailTemplate = nil
        appState.selectedEmailUnconfirmedQSOs = []
        appState.selectedEmailIncomingRequest = nil
        appState.incomingEmailDraftNotice = ""
    }
}

// MARK: - SMTP & Station Settings Sheet
struct SMTPSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    var embeddedInSettings = false
    @AppStorage("smtpHost") private var smtpHost = "smtp.gmail.com"
    @AppStorage("smtpPort") private var smtpPort = "465"
    @AppStorage("smtpUser") private var smtpUser = ""
    @State private var smtpPass = ""
    @State private var saveStatus = ""
    @AppStorage("qslCardDeliveryEmailSubject") private var qslCardDeliveryEmailSubject = "QSL Card for our QSO - {CALLSIGN} de {MY_CALL}"
    @AppStorage("qslCardDeliveryEmailBody") private var qslCardDeliveryEmailBody = """
Hello {NAME},

It was a genuine pleasure to meet you on the air. I have attached my QSL card for our recorded contact.{QSO_DETAILS}

Thank you for the QSO. This card was prepared with YAAM.

Warm 73,
{MY_CALL}
"""
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "server.rack")
                    .font(.title)
                    .foregroundColor(.blue)
                Text("SMTP & Station Configuration")
                    .font(.headline)
            }
            
            Text("Configure SMTP delivery. For Gmail / Google Workspace, use your 16-character App Password.")
                .font(.caption)
                .foregroundColor(.secondary)
            
            Form {
                LabeledContent("Active station:", value: appState.currentStationCallsign)
                TextField("SMTP Host (e.g. smtp.gmail.com):", text: $smtpHost)
                TextField("SMTP Port (465 for SSL or 587 for TLS):", text: $smtpPort)
                TextField("Email Address:", text: $smtpUser)
                SecureField("New App Password (blank keeps the saved password):", text: $smtpPass)
            }
            .padding(.vertical, 8)

            if embeddedInSettings {
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Label("QSL Card Delivery Template", systemImage: "envelope.badge")
                        .font(.headline)
                    TextField("Subject", text: $qslCardDeliveryEmailSubject)
                    TextEditor(text: $qslCardDeliveryEmailBody)
                        .font(.system(.body, design: .monospaced))
                        .frame(minHeight: 150)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.3)))
                    Text("Available: {CALLSIGN}, {NAME}, {MY_CALL}, {QSO_DETAILS}, {YAAM_APP}. Changes apply to the next QSL email.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            
            if embeddedInSettings {
                Label("Server settings update immediately. Save the app password once after editing it.", systemImage: "lock.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack {
                    Button {
                        saveSettings(closeWhenFinished: false)
                    } label: {
                        Label("Save Email Password", systemImage: "checkmark.circle")
                    }
                    .buttonStyle(.borderedProminent)

                    Button("Remove Password", role: .destructive) {
                        let removed = CredentialVault.delete(.smtpPassword)
                        if removed { smtpPass = "" }
                        saveStatus = removed ? "Removed" : credentialSaveFailure("The password could not be removed from the credential vault.")
                    }

                    if !saveStatus.isEmpty {
                        Text(saveStatus)
                            .font(.caption)
                            .foregroundStyle(["Saved", "Removed"].contains(saveStatus) ? .green : .orange)
                    }
                }
            } else {
                HStack {
                    Spacer()
                    Button("Save & Close") {
                        saveSettings(closeWhenFinished: true)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(20)
        .frame(width: embeddedInSettings ? nil : 480)
    }

    private func saveSettings(closeWhenFinished: Bool) {
        UserDefaults.standard.set(smtpHost.isEmpty ? "smtp.gmail.com" : smtpHost, forKey: "smtpHost")
        UserDefaults.standard.set(smtpPort.isEmpty ? "465" : smtpPort, forKey: "smtpPort")
        UserDefaults.standard.set(smtpUser, forKey: "smtpUser")
        let cleanPassword = smtpPass.replacingOccurrences(of: " ", with: "")
        let didSave = cleanPassword.isEmpty || CredentialVault.set(cleanPassword, for: .smtpPassword)
        if didSave, !cleanPassword.isEmpty { smtpPass = "" }
        saveStatus = didSave ? "Saved" : credentialSaveFailure("The password could not be saved.")
        if didSave, closeWhenFinished { dismiss() }
    }

    private func credentialSaveFailure(_ fallback: String) -> String {
        if let reason = CredentialVault.accessFailureMessage, !reason.isEmpty { return "\(fallback) \(reason)" }
        return "\(fallback) Check Settings > Data Safety & Backups for credential vault status."
    }
}
