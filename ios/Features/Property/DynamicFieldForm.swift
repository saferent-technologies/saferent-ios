//
//  DynamicFieldForm.swift
//  SafeRent
//
//  Server-driven form (Android DynamicFieldForm): text, numbers, money, yes / no, disclosure,
//  select and date fields; hidden follow-ups (ShownWhen) disappear and are never sent.
//

import SwiftUI

struct DynamicFieldForm: View {
    let fields: [FieldDef]
    @Binding var values: [String: String]
    var errors: [String: FieldError] = [:]
    var disabled = false
    var readOnlyKeys: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(FormVisibility.visible(fields, values)) { f in
                field(f)
            }
        }
    }

    private func binding(_ key: String) -> Binding<String> {
        Binding(get: { values[key] ?? "" }, set: { values[key] = $0 })
    }

    private func title(_ f: FieldDef) -> String {
        let required = FieldValidator.isRequired(f, values)
        return f.label + (required ? " *" : "")
    }

    @ViewBuilder
    private func field(_ f: FieldDef) -> some View {
        let err = errors[f.key]?.message
        let ro = disabled || readOnlyKeys.contains(f.key)
        switch f.type {
        case .boolean:
            Toggle(isOn: Binding(get: { values[f.key] == "true" }, set: { values[f.key] = $0 ? "true" : "" })) {
                Text(f.label).font(.inter(14, .medium)).foregroundStyle(AppColors.ink)
            }
            .tint(AppColors.orange)
            .disabled(ro)
        case .disclosure, .select:
            VStack(alignment: .leading, spacing: 6) {
                Text(title(f)).font(.inter(14, .medium)).foregroundStyle(AppColors.ink)
                if f.type == .disclosure && f.options.count <= 4 {
                    Picker(f.label, selection: binding(f.key)) {
                        ForEach(f.options, id: \.self) { o in Text(optionLabel(o)).tag(o) }
                    }
                    .pickerStyle(.segmented)
                    .disabled(ro)
                } else {
                    Menu {
                        if !FieldValidator.isRequired(f, values) { Button(Str.add_property_cancel) { values[f.key] = "" } }
                        ForEach(f.options, id: \.self) { o in Button(optionLabel(o)) { values[f.key] = o } }
                    } label: {
                        HStack {
                            Text((values[f.key] ?? "").isEmpty ? Str.inv_choose : optionLabel(values[f.key] ?? ""))
                                .foregroundStyle((values[f.key] ?? "").isEmpty ? AppColors.muted : AppColors.ink)
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down").foregroundStyle(AppColors.body)
                        }
                        .fieldBox(error: err != nil)
                    }
                    .disabled(ro)
                }
                if let err { Text(err).font(.inter(12)).foregroundStyle(AppColors.error) }
            }
        case .date:
            DateField(label: title(f), iso: binding(f.key), error: err)
                .disabled(ro)
        case .textarea:
            LabeledField(label: title(f), text: limited(f), axis: .vertical, disabled: ro)
                .overlay(alignment: .bottom) { EmptyView() }
            if let err { Text(err).font(.inter(12)).foregroundStyle(AppColors.error) }
        default:
            let keyboard: UIKeyboardType = f.digitsOnly || f.type == .integer ? .numberPad : (f.type.numeric ? .decimalPad : .default)
            LabeledField(label: title(f) + (f.type == .money ? "" : ""), text: limited(f), keyboard: keyboard, error: err, disabled: ro)
        }
    }

    private func limited(_ f: FieldDef) -> Binding<String> {
        Binding(get: { values[f.key] ?? "" }, set: { v in
            var t = v
            if f.digitsOnly || f.type == .integer {
                let neg = f.type == .integer && (f.min ?? 0) < 0 && t.hasPrefix("-")
                t = (neg ? "-" : "") + t.filter(\.isNumber)
            } else if f.type == .decimal || f.type == .money {
                var dot = false
                t = t.filter { c in if c == "." { if dot { return false }; dot = true; return true }; return c.isNumber }
            }
            if let m = f.maxLength { t = String(t.prefix(m)) }
            values[f.key] = t
        })
    }
}

/// Server enum value → label ("NOT_DISCLOSED" → "Not disclosed").
func optionLabel(_ v: String) -> String {
    switch v.uppercased() {
    case "YES": return Str.inv_yes
    case "NO": return Str.inv_no
    case "NOT_APPLICABLE": return "N/A"
    case "NOT_DISCLOSED": return "Not disclosed"
    default: return humanize(v)
    }
}
