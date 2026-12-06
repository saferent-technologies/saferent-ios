//
//  RentViews.swift
//  SafeRent
//
//  Landlord rent (dues by month, reminders, payment proofs to check), tenant payments (deposit,
//  dues, send proof, use deposit), transactions and receipts (Android Rent / TenantPayments /
//  Transactions / ReceiptSheet).
//

import SwiftUI
import PhotosUI
import PDFKit

// MARK: - Landlord rent

struct RentView: View {
    @State private var bucket: RentBucket = .expected
    @State private var period = ""
    @State private var dues: [RentDue] = []
    @State private var total = ""
    @State private var loading = true
    @State private var error: String?
    @State private var snack: String?
    @State private var requests: [PaymentRequest] = []
    @State private var showRequests = false
    @State private var receipt: RentReceipt?

    /// Dashboard rent boxes open the list on their own bucket and month (Android RentIntent.Open).
    init(bucket: RentBucket = .expected, period: String = "") {
        _bucket = State(initialValue: bucket)
        _period = State(initialValue: period)
    }

    var body: some View {
        List {
            Section {
                Picker("", selection: $bucket) {
                    Text(Str.home_rent_expected).tag(RentBucket.expected)
                    Text(Str.home_rent_collected).tag(RentBucket.collected)
                    Text(Str.rent_overdue).tag(RentBucket.overdue)
                }
                .pickerStyle(.segmented)
                HStack {
                    Button { shift(-1) } label: { Image(systemName: "chevron.left") }
                    Spacer()
                    Text(monthLabel).font(.inter(15, .medium))
                    Spacer()
                    Button { shift(1) } label: { Image(systemName: "chevron.right") }
                }
                .buttonStyle(.borderless)
                if !total.isEmpty { KeyValueRow(key: F(Str.rent_total_n, dues.count), value: Money.rupees(total)) }
                if !requests.isEmpty {
                    Button { showRequests = true } label: { Label(Plural.rent_requests_banner(requests.count) + " " + Str.rent_review, systemImage: "doc.text.magnifyingglass") }
                        .tint(AppColors.orangeText)
                }
            }
            if loading { ProgressView() }
            else if let error { ErrorRetryView(message: error) { Task { await load() } } }
            else if dues.isEmpty { Text(bucket == .expected ? Str.rent_empty_expected : (bucket == .collected ? Str.rent_empty_collected : Str.rent_empty_overdue)).foregroundStyle(AppColors.body) }
            ForEach(dues) { d in
                VStack(alignment: .leading, spacing: 4) {
                    HStack { Text(d.tenantName).font(.inter(15, .medium)); Spacer(); Text(Money.rupees(d.amount)).font(.inter(15, .medium)) }
                    Text([d.propertyTitle, d.place].filter { !$0.isEmpty }.joined(separator: " · ")).font(.inter(12)).foregroundStyle(AppColors.body)
                    if d.isPaid { Text(F(Str.rent_paid_on, DateText.pretty(d.paidAt))).font(.inter(12)).foregroundStyle(AppColors.green) }
                    else if let o = d.daysOverdue, o > 0 { Text(F(Str.rent_days_overdue, o)).font(.inter(12)).foregroundStyle(AppColors.error) }
                    else { Text(F(Str.rent_due_on, DateText.pretty(d.dueDate))).font(.inter(12)).foregroundStyle(AppColors.body) }
                    if d.hasMaintenance { Text(F(Str.pay_split, Money.rupees(d.rentAmount), Money.rupees(d.maintenanceAmount))).font(.inter(11)).foregroundStyle(AppColors.body) }
                    HStack {
                        if let r = d.receipt { Button(Str.rent_receipt) { receipt = r }.buttonStyle(.bordered) }
                        if d.canRemind && !d.isPaid {
                            Button(Str.rent_send_reminder) { Task { switch await RentRepository.shared.remind(d.id) { case .success(let m): snack = m.nilIfEmpty ?? Str.rent_reminder_sent; await load(); case .failure(let e): snack = e.shown } } }
                                .buttonStyle(.bordered)
                        }
                        if let at = d.lastReminderAt { Text(F(Str.rent_reminded_on, DateText.pretty(at))).font(.inter(11)).foregroundStyle(AppColors.body) }
                    }
                    .controlSize(.small).tint(AppColors.orangeText)
                }
            }
        }
        .navigationTitle(Str.rent_title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { NavigationLink(value: MoneyRoute.transactions) { Image(systemName: "list.bullet.rectangle") }.accessibilityLabel(Str.transactions_title) }
            if Prefs.activeRole == UserRole.landlord.rawValue {
                ToolbarItem(placement: .topBarTrailing) { NavigationLink(value: ManageRoute.feature(.reminders, propertyId: nil, leaseId: nil)) { Image(systemName: "bell.and.waves.left.and.right") }.accessibilityLabel(Str.rem_button) }
            }
        }
        .refreshable { await load() }
        .task(id: "\(bucket.rawValue)|\(period)") { await load() }
        .snackbar($snack)
        .sheet(isPresented: $showRequests) { NavigationStack { PaymentRequestsView { Task { await load() } } } }
        .sheet(item: $receipt) { r in ReceiptView(receipt: r) }
    }

    private var monthLabel: String {
        let p = period.isEmpty ? String(SimpleDate.today().iso.prefix(7)) : period
        guard let d = SimpleDate.parse(p + "-01") else { return p }
        let f = DateFormatter(); f.dateFormat = "MMMM yyyy"
        return f.string(from: d.date)
    }

    private func shift(_ months: Int) {
        let p = period.isEmpty ? String(SimpleDate.today().iso.prefix(7)) : period
        guard let d = SimpleDate.parse(p + "-01"), let n = Calendar(identifier: .gregorian).date(byAdding: .month, value: months, to: d.date) else { return }
        period = String(SimpleDate.from(n).iso.prefix(7))
    }

    private func load() async {
        loading = dues.isEmpty
        let r = await RentRepository.shared.dues(bucket, period: period)
        loading = false
        switch r {
        case .success(let v): dues = v.items; total = v.total; if period.isEmpty, !v.period.isEmpty { period = v.period }; error = nil
        case .failure(let e): error = e.shown
        }
        if case .success(let reqs) = await RentRepository.shared.paymentRequests() { requests = reqs }
    }
}

struct PaymentRequestsView: View {
    let onChange: () -> Void
    @State private var items: [PaymentRequest] = []
    @State private var approve: PaymentRequest?
    @State private var reject: PaymentRequest?
    @State private var amount = ""
    @State private var reason = ""
    @State private var proof: String?
    @State private var snack: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if items.isEmpty { Text(Str.rent_requests_empty).foregroundStyle(AppColors.body) }
            ForEach(items) { r in
                VStack(alignment: .leading, spacing: 6) {
                    HStack { Text(r.tenantName).font(.inter(15, .medium)); Spacer(); Text(Money.rupees(r.amount)).font(.inter(15, .medium)) }
                    if !r.dueAmount.isEmpty { Text(F(Str.rent_of_due, Money.rupees(r.dueAmount))).font(.inter(12)).foregroundStyle(AppColors.body) }
                    Text([r.propertyTitle, r.place, r.period].filter { !$0.isEmpty }.joined(separator: " · ")).font(.inter(12)).foregroundStyle(AppColors.body)
                    if r.fromDeposit { Text(Str.rent_from_deposit).font(.inter(12)).foregroundStyle(AppColors.amber) }
                    else if !r.transactionId.isEmpty { Text("\(Str.pay_txn_id): \(r.transactionId)").font(.inter(12)).textSelection(.enabled) }
                    Text(F(Str.rent_sent_on, DateText.pretty(r.createdAt))).font(.inter(11)).foregroundStyle(AppColors.body)
                    HStack {
                        if !r.proofUrl.isEmpty { Button(Str.rent_view_screenshot) { proof = r.proofUrl }.buttonStyle(.bordered) }
                        Spacer()
                        Button(Str.rent_reject, role: .destructive) { reason = ""; reject = r }.buttonStyle(.bordered)
                        Button(Str.rent_approve) { amount = r.amount; approve = r }.buttonStyle(.borderedProminent).tint(AppColors.orange)
                    }
                    .controlSize(.small)
                }
            }
        }
        .navigationTitle(Str.rent_requests_title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(Str.ok) { dismiss() } } }
        .task { await load() }
        .snackbar($snack)
        .alert(Str.rent_approve_title, isPresented: Binding(get: { approve != nil }, set: { if !$0 { approve = nil } })) {
            TextField(Str.rent_amount_received, text: $amount).keyboardType(.decimalPad)
            Button(Str.rent_approve) { if let r = approve { Task { await act(RentRepository.shared.approve(r.id, amount: amount)) } } }
            Button(Str.add_property_cancel, role: .cancel) {}
        } message: { Text(Str.rent_approve_body) }
        .alert(Str.rent_reject_title, isPresented: Binding(get: { reject != nil }, set: { if !$0 { reject = nil } })) {
            TextField(Str.rent_reject_reason, text: $reason)
            Button(Str.rent_reject, role: .destructive) { if let r = reject { Task { await act(RentRepository.shared.reject(r.id, reason: reason)) } } }
            Button(Str.add_property_cancel, role: .cancel) {}
        }
        .sheet(item: Binding(get: { proof.map { IdentifiedString(value: $0) } }, set: { proof = $0?.value })) { p in
            RemoteImage(url: p.value, contentMode: .fit).padding().presentationDetents([.large])
        }
    }

    private func load() async { if case .success(let v) = await RentRepository.shared.paymentRequests() { items = v } }
    private func act(_ r: Result<String, AppError>) async {
        switch r { case .success(let m): snack = m.nilIfEmpty; await load(); onChange(); case .failure(let e): snack = e.shown }
    }
}

struct IdentifiedString: Identifiable { let value: String; var id: String { value } }

// MARK: - Tenant payments

struct TenantPaymentsView: View {
    let leaseId: String
    var isLandlord = false
    @State private var data: TenantPayments?
    @State private var error: String?
    @State private var snack: String?
    @State private var proofFor: RentDue?
    @State private var depositFor: RentDue?
    @State private var receipt: RentReceipt?
    @State private var recordDeposit = false

    var body: some View {
        List {
            if let error, data == nil { ErrorRetryView(message: error) { Task { await load() } } }
            if let d = data {
                if let dep = d.deposit {
                    Section(Str.pay_deposit) {
                        KeyValueRow(key: Str.pay_deposit, value: Money.rupees(dep.amount))
                        HStack {
                            StatusChip(text: dep.paid ? Str.pay_deposit_paid : Str.pay_deposit_not_paid, tone: dep.paid ? .green : .amber)
                            if dep.paid, !dep.paidAt.isEmpty { Text(F(Str.lease_deposit_received_on, DateText.pretty(dep.paidAt))).font(.inter(12)).foregroundStyle(AppColors.body) }
                            Spacer()
                            if let r = dep.receipt { Button(Str.rent_receipt) { receipt = r }.buttonStyle(.bordered).controlSize(.small) }
                        }
                        if !dep.paid && !isLandlord { Text(Str.pay_deposit_hint).font(.inter(12)).foregroundStyle(AppColors.body) }
                        if !dep.paid && isLandlord { Button(Str.lease_mark_deposit) { recordDeposit = true } }
                    }
                }
                Section(F(Str.pay_pending, d.pending.count)) {
                    if d.pending.isEmpty { Text(Str.pay_all_clear).foregroundStyle(AppColors.body) }
                    ForEach(d.pending) { due in dueRow(due, deposit: d.deposit) }
                }
                Section(Str.pay_history) {
                    if d.paid.isEmpty { Text(Str.pay_no_history).foregroundStyle(AppColors.body) }
                    ForEach(d.paid) { due in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(due.period.isEmpty ? DateText.pretty(due.dueDate) : due.period).font(.inter(14, .medium))
                                Text(F(Str.rent_paid_on, DateText.pretty(due.paidAt))).font(.inter(12)).foregroundStyle(AppColors.body)
                            }
                            Spacer()
                            Text(Money.rupees(due.paidAmount.isEmpty ? due.amount : due.paidAmount))
                            if let r = due.receipt { Button(Str.rent_receipt) { receipt = r }.buttonStyle(.bordered).controlSize(.small) }
                        }
                    }
                }
            } else if error == nil { ProgressView() }
        }
        .tint(AppColors.orangeText)
        .navigationTitle(Str.pay_title)
        .refreshable { await load() }
        .task { await load() }
        .snackbar($snack)
        .sheet(item: $proofFor) { due in ProofSheet(due: due) { m in proofFor = nil; snack = m.nilIfEmpty; Task { await load() } } }
        .sheet(item: $receipt) { r in ReceiptView(receipt: r) }
        .alert(Str.pay_use_deposit_title, isPresented: Binding(get: { depositFor != nil }, set: { if !$0 { depositFor = nil } })) {
            Button(Str.pay_use_deposit_send) { if let d = depositFor { Task { switch await RentRepository.shared.useDeposit(dueId: d.id) { case .success(let m): snack = m.nilIfEmpty; await load(); case .failure(let e): snack = e.shown } } } }
            Button(Str.add_property_cancel, role: .cancel) {}
        } message: { Text(F(Str.pay_use_deposit_body, Money.rupees(depositFor?.amount ?? ""))) }
        .sheet(isPresented: $recordDeposit) { DepositSheet(leaseId: leaseId, amount: data?.deposit?.amount ?? "") { m in recordDeposit = false; snack = m.nilIfEmpty; Task { await load() } } }
    }

    private func dueRow(_ due: RentDue, deposit: DepositInfo?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(due.period.isEmpty ? F(Str.rent_due_on, DateText.pretty(due.dueDate)) : due.period).font(.inter(14, .medium))
                Spacer()
                Text(Money.rupees(due.amount)).font(.inter(15, .medium))
            }
            if due.hasMaintenance { Text(F(Str.pay_split, Money.rupees(due.rentAmount), Money.rupees(due.maintenanceAmount))).font(.inter(11)).foregroundStyle(AppColors.body) }
            if let o = due.daysOverdue, o > 0 { Text(F(Str.rent_days_overdue, o)).font(.inter(12)).foregroundStyle(AppColors.error) }
            if due.requestPending { Text(Str.pay_proof_waiting).font(.inter(12)).foregroundStyle(AppColors.amber) }
            else if let n = due.requestNote, due.requestStatus == "REJECTED" { Text(F(Str.pay_proof_rejected, n)).font(.inter(12)).foregroundStyle(AppColors.error) }
            if !isLandlord && !due.requestPending {
                HStack {
                    Button(Str.pay_update_paid) { proofFor = due }.buttonStyle(.borderedProminent).tint(AppColors.orange)
                    if deposit?.canUseForRent == true { Button(F(Str.pay_use_deposit, Money.rupees(deposit?.usable ?? ""))) { depositFor = due }.buttonStyle(.bordered) }
                }
                .controlSize(.small)
            }
        }
    }

    private func load() async {
        switch await RentRepository.shared.tenantPayments(leaseId: leaseId) {
        case .success(let d): data = d; error = nil
        case .failure(let e): error = e.shown
        }
    }
}

private struct ProofSheet: View {
    let due: RentDue
    let onDone: (String) -> Void
    @State private var amount = ""
    @State private var txn = ""
    @State private var item: PhotosPickerItem?
    @State private var jpeg: Data?
    @State private var busy = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Text(Str.pay_update_paid_hint).font(.inter(12)).foregroundStyle(AppColors.body)
                LabeledField(label: Str.pay_amount_paid, text: $amount.money(), keyboard: .decimalPad)
                LabeledField(label: Str.pay_txn_id, text: $txn, placeholder: Str.pay_txn_hint, error: !txn.isEmpty && !PaymentProofRules.txnOk(txn) ? Str.pay_txn_error : nil)
                PhotosPicker(selection: $item, matching: .screenshots) {
                    Label(jpeg == nil ? Str.pay_add_screenshot : Str.pay_change_screenshot, systemImage: "photo")
                }
                if let jpeg, let img = UIImage(data: jpeg) { Image(uiImage: img).resizable().scaledToFit().frame(maxHeight: 220) }
                if let error { Text(error).foregroundStyle(AppColors.error) }
            }
            .tint(AppColors.orange)
            .navigationTitle(Str.pay_form_title)
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { if amount.isEmpty { amount = due.amount } }
            .onChange(of: item) { _, i in
                Task {
                    guard let d = try? await i?.loadTransferable(type: Data.self), let img = UIImage(data: d), let j = ImageTools.jpeg(img, maxSide: 1600, quality: 0.8) else { error = Str.pay_proof_unreadable; return }
                    jpeg = j; error = nil
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Str.add_property_cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Str.pay_send_proof) {
                        guard let jpeg else { return }
                        Task {
                            busy = true
                            let r = await RentRepository.shared.sendProof(dueId: due.id, amount: amount, transactionId: txn, jpeg: jpeg)
                            busy = false
                            switch r { case .success(let m): onDone(m); case .failure(let e): error = e.shown }
                        }
                    }
                    .disabled(busy || jpeg == nil || !PaymentProofRules.amountOk(amount) || !PaymentProofRules.txnOk(txn))
                }
            }
        }
    }
}

private struct DepositSheet: View {
    let leaseId: String
    @State var amount: String
    let onDone: (String) -> Void
    @State private var date = SimpleDate.today().iso
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Text(Str.lease_deposit_info).font(.inter(12)).foregroundStyle(AppColors.body)
                LabeledField(label: Str.rent_amount_received, text: $amount.money(), keyboard: .decimalPad)
                DateField(label: Str.lease_deposit_date, iso: $date, range: Date().addingTimeInterval(-3 * 365 * 86400)...Date())
                if let error { Text(error).foregroundStyle(AppColors.error) }
            }
            .tint(AppColors.orange)
            .navigationTitle(Str.lease_mark_deposit)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Str.add_property_cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Str.lease_deposit_save) {
                        Task { switch await RentRepository.shared.recordDeposit(leaseId: leaseId, amount: amount, receivedOn: date) { case .success(let m): onDone(m); case .failure(let e): error = e.shown } }
                    }
                    .disabled(!PaymentProofRules.amountOk(amount))
                }
            }
        }
    }
}

// MARK: - Transactions / receipts

enum MoneyRoute: Hashable { case transactions, rent, rentOf(RentBucket, String), payments(String), documents, kyc, ownerDetails, announcements, notifications, support, myVisits, homeAlerts }

struct TransactionsView: View {
    @State private var items: [RentTransaction] = []
    @State private var page = 1
    @State private var more = false
    @State private var loading = true
    @State private var receipt: RentReceipt?

    var body: some View {
        List {
            if loading && items.isEmpty { ProgressView() }
            else if items.isEmpty { Text(Str.transactions_empty).foregroundStyle(AppColors.body) }
            ForEach(Dictionary(grouping: items, by: \.month).sorted { $0.key > $1.key }, id: \.key) { group in
                Section(monthTitle(group.key)) {
                    ForEach(group.value) { t in
                        Button { if let r = t.receipt { receipt = r } } label: {
                            HStack {
                                Image(systemName: t.isIn ? "arrow.down.left.circle.fill" : "arrow.up.right.circle.fill").foregroundStyle(t.isIn ? AppColors.green : AppColors.amber)
                                VStack(alignment: .leading) {
                                    Text(humanize(t.kind)).font(.inter(14, .medium)).foregroundStyle(AppColors.ink)
                                    Text([t.tenantName, t.propertyTitle, t.place].filter { !$0.isEmpty }.joined(separator: " · ")).font(.inter(12)).foregroundStyle(AppColors.body)
                                    Text(DateText.dateTime(t.at)).font(.inter(11)).foregroundStyle(AppColors.body)
                                }
                                Spacer()
                                Text((t.isIn ? "+" : "-") + Money.rupees(t.amount)).font(.inter(14, .medium)).foregroundStyle(AppColors.ink)
                            }
                        }
                        .buttonStyle(.plain)
                        .onAppear { if t.id == items.last?.id && more { Task { await load(page + 1) } } }
                    }
                }
            }
        }
        .navigationTitle(Str.transactions_title)
        .refreshable { await load(1) }
        .task { await load(1) }
        .sheet(item: $receipt) { ReceiptView(receipt: $0) }
    }

    private func monthTitle(_ m: String) -> String {
        guard let d = SimpleDate.parse(m + "-01") else { return m }
        let f = DateFormatter(); f.dateFormat = "MMMM yyyy"
        return f.string(from: d.date)
    }

    private func load(_ p: Int) async {
        loading = true
        if case .success(let pg) = await RentRepository.shared.transactions(page: p) {
            items = p == 1 ? pg.items : items + pg.items
            page = pg.page; more = pg.hasMore
        }
        loading = false
    }
}

struct ReceiptView: View {
    let receipt: RentReceipt
    @State private var pdf: Data?
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let pdf { PDFKitView(data: pdf) }
                else if failed {
                    VStack(spacing: 12) {
                        KeyValueRow(key: Str.rent_amount_paid, value: Money.rupees(receipt.amount))
                        KeyValueRow(key: Str.rent_r_for, value: receipt.period)
                        KeyValueRow(key: Str.rent_r_paid_on, value: DateText.pretty(receipt.paidAt))
                        KeyValueRow(key: Str.rent_r_mode, value: humanize(receipt.mode))
                        Spacer()
                    }
                    .padding(20)
                } else { ProgressView() }
            }
            .navigationTitle(receipt.number.isEmpty ? Str.rent_receipt : receipt.number)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Str.ok) { dismiss() } }
                if let url = pdfFile { ToolbarItem(placement: .primaryAction) { ShareLink(item: url) { Image(systemName: "square.and.arrow.up") } } }
            }
            .task {
                if let d = await RentRepository.shared.receiptPdf(receipt.id), d.starts(with: Array("%PDF".utf8)) { pdf = d } else { failed = true }
            }
        }
    }

    private var pdfFile: URL? {
        guard let pdf else { return nil }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("SafeRent-receipt-\(receipt.number.isEmpty ? receipt.id : receipt.number).pdf")
        try? pdf.write(to: u)
        return u
    }
}

struct PDFKitView: UIViewRepresentable {
    let data: Data
    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.document = PDFDocument(data: data)
        return v
    }
    func updateUIView(_ v: PDFView, context: Context) {}
}
