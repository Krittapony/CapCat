import SwiftUI

/// Battery health and free disk space at a glance. `compact` is used in the menu bar panel.
struct SystemStatusView: View {
    var compact = false

    private var monitor: SystemMonitor { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 12) {
            if let battery = monitor.battery {
                batteryRow(battery)
            }
            if let disk = monitor.disk {
                diskRow(disk)
            }
        }
        .padding(compact ? 10 : 12)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onAppear { monitor.refresh() }
    }

    // MARK: - Battery

    private func batteryRow(_ battery: SystemMonitor.Battery) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                icon(batterySymbol(battery), tint: battery.isCharging ? .green : chargeColor(battery.charge))
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("แบตเตอรี่ \(battery.charge)%", "Battery \(battery.charge)%"))
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(batteryDetail(battery))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if let health = battery.health {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text("\(health)%")
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .foregroundStyle(healthColor(health))
                        Text(L("สุขภาพ", "Health"))
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if !compact, let health = battery.health {
                meter(Double(health) / 100, tint: healthColor(health))
                    .help(L("ความจุสูงสุดเทียบกับตอนแบตใหม่", "Maximum capacity relative to when new"))
            }
        }
    }

    private func batteryDetail(_ battery: SystemMonitor.Battery) -> String {
        var parts: [String] = []
        if battery.isCharging {
            parts.append(L("กำลังชาร์จ", "Charging"))
        } else if battery.isPluggedIn {
            parts.append(L("เสียบปลั๊กอยู่", "Plugged in"))
        } else if let minutes = battery.minutesRemaining {
            parts.append(L("เหลือ \(minutes / 60) ชม. \(minutes % 60) น.", "\(minutes / 60)h \(minutes % 60)m left"))
        }
        if let cycles = battery.cycles {
            if let max = battery.maxCycles {
                parts.append(L("\(cycles)/\(max) รอบ", "\(cycles)/\(max) cycles"))
            } else {
                parts.append(L("\(cycles) รอบ", "\(cycles) cycles"))
            }
        }
        return parts.joined(separator: " • ")
    }

    private func batterySymbol(_ battery: SystemMonitor.Battery) -> String {
        if battery.isCharging { return "battery.100percent.bolt" }
        switch battery.charge {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    // MARK: - Disk

    private func diskRow(_ disk: SystemMonitor.Disk) -> some View {
        let freeFraction = disk.total > 0 ? Double(disk.free) / Double(disk.total) : 1
        let tint: Color = freeFraction < 0.1 ? .red : freeFraction < 0.2 ? Brand.primary : .green
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                icon("internaldrive.fill", tint: tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("ว่าง \(bytes(disk.free))", "\(bytes(disk.free)) free"))
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(L("จาก \(bytes(disk.total))", "of \(bytes(disk.total))"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Text("\(Int((disk.usedFraction * 100).rounded()))%")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(tint)
                    .help(L("พื้นที่ที่ใช้ไป", "Used"))
            }
            if !compact {
                meter(disk.usedFraction, tint: tint)
            }
            if freeFraction < 0.1 {
                Label(L("พื้นที่ใกล้เต็ม วิดีโออาจบันทึกไม่ได้", "Almost full — videos may fail to save"),
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.red)
            }
        }
    }

    // MARK: - Pieces

    private func icon(_ symbol: String, tint: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: compact ? 26 : 30, height: compact ? 26 : 30)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func meter(_ fraction: Double, tint: Color) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule().fill(tint.gradient)
                    .frame(width: max(4, geometry.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: 5)
    }

    private func chargeColor(_ charge: Int) -> Color {
        charge <= 20 ? .red : charge <= 40 ? Brand.primary : .green
    }

    private func healthColor(_ health: Int) -> Color {
        health >= 80 ? .green : health >= 60 ? Brand.primary : .red
    }

    private func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
}

#Preview {
    SystemStatusView()
        .frame(width: 270)
        .padding()
}
