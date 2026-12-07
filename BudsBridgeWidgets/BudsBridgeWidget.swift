import SwiftUI
import WidgetKit

struct BudsBridgeEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

extension BudsBridgeEntry {
    static var preview: BudsBridgeEntry {
        BudsBridgeEntry(date: .now, snapshot: .preview)
    }
}

struct BudsBridgeProvider: TimelineProvider {
    func placeholder(in context: Context) -> BudsBridgeEntry {
        .preview
    }

    func getSnapshot(in context: Context, completion: @escaping (BudsBridgeEntry) -> Void) {
        if context.isPreview {
            completion(.preview)
        } else {
            completion(BudsBridgeEntry(date: .now, snapshot: WidgetSnapshotStore.read()))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BudsBridgeEntry>) -> Void) {
        let entry = BudsBridgeEntry(date: .now, snapshot: WidgetSnapshotStore.read())
        // 应用在状态变化时会主动刷新时间线；这里的兜底刷新只负责让
        // 快照文件里正在增长的聆听时长跟上。
        let refresh = Calendar.current.date(byAdding: .minute, value: 15, to: .now)
            ?? Date.now.addingTimeInterval(15 * 60)
        completion(Timeline(entries: [entry], policy: .after(refresh)))
    }
}

struct BudsBridgeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "BudsBridgeWidget", provider: BudsBridgeProvider()) { entry in
            BudsBridgeWidgetView(entry: entry)
        }
        .configurationDisplayName("耳机状态")
        .description("耳机电量、聆听模式与使用统计。")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .systemLarge,
            .systemExtraLarge,
        ])
        .contentMarginsDisabled()
    }
}

struct BudsBridgeWidgetView: View {
    let entry: BudsBridgeEntry

    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if let snapshot = entry.snapshot {
                switch family {
                case .systemSmall:
                    SmallBudsWidgetView(snapshot: snapshot)
                case .systemMedium:
                    MediumBudsWidgetView(snapshot: snapshot)
                case .systemExtraLarge:
                    ExtraLargeBudsWidgetView(snapshot: snapshot)
                default:
                    LargeBudsWidgetView(snapshot: snapshot)
                }
            } else {
                EmptyBudsWidgetView()
            }
        }
        .containerBackground(for: .widget) {
            WidgetBackground()
        }
    }
}

// MARK: - 预览

struct BudsBridgeWidget_Previews: PreviewProvider {
    static var previews: some View {
        Group {
            BudsBridgeWidgetView(entry: .preview)
                .previewContext(WidgetPreviewContext(family: .systemSmall))
            BudsBridgeWidgetView(entry: .preview)
                .previewContext(WidgetPreviewContext(family: .systemMedium))
            BudsBridgeWidgetView(entry: .preview)
                .previewContext(WidgetPreviewContext(family: .systemLarge))
        }
    }
}
