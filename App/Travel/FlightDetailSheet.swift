// [travel] Flight detail sheet: route & schedule, fare/bag/change/refund policies, multi-leg segments,
// Why It Fits, Cautions, Book Flight (auto-hidden once booking is requested), Watch Price, and Open Site.

import SwiftUI
import UIKit

enum FlightDetailSheet {
    @discardableResult
    static func present(_ flight: TravelCards.Flight,
                        asks: Set<TravelCards.Ask>,
                        bookingLocked: Bool,
                        from vc: UIViewController,
                        onAsk: @escaping (TravelCards.Ask) -> Void) -> UIViewController {
        let box = WeakPresenterBox(vc: nil)
        let host = UIHostingController(rootView: InkBotScaledRoot(FlightDetailView(
            flight: flight,
            asks: asks,
            bookingLocked: bookingLocked,
            onAsk: { ask in
                vc.dismiss(animated: true) { onAsk(ask) }
            },
            onOpenSite: {
                LinkOpener.open(flight.url, from: box.vc ?? vc)
            }
        )))
        box.vc = host
        let sheet = ChatSheet.wrap(host, title: flight.routeLabel, detents: [.medium(), .large()])
        ChatSheet.wrapTitle(host)
        #if targetEnvironment(macCatalyst)
        SheetStyle.macPage(sheet, width: dp(620), from: vc)
        #else
        SheetStyle.widen(sheet, to: 620, from: vc)
        #endif
        vc.present(sheet, animated: true)
        return sheet
    }

    private final class WeakPresenterBox {
        weak var vc: UIViewController?
        init(vc: UIViewController?) { self.vc = vc }
    }
}

/// Shared travel detail column. The presented sheet or split pane owns its margins.
struct TravelDetailColumn<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        GeometryReader { pane in
            ScrollView {
                VStack(alignment: .leading, spacing: dp(InkBotSpacing.itemGap)) {
                    content()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, DeviceWord.isMac ? dp(16) : InkBotSpacing.inset(pane.size.width))
                .padding(.vertical, dp(InkBotSpacing.itemGap))
            }
        }
    }
}

/// Keep amounts intact. When the title and price need more room, read them top to bottom.
struct TravelDetailPair<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: (HorizontalAlignment) -> Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 0) {
                leading().fixedSize()
                Spacer(minLength: dp(InkBotSpacing.controlGap))
                trailing(.trailing).fixedSize()
            }
            VStack(alignment: .leading, spacing: dp(InkBotSpacing.controlGap)) {
                leading()
                trailing(.leading)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct TravelDetailActions<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var size
    @ViewBuilder var content: () -> Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if !size.isAccessibilitySize {
                HStack(spacing: dp(InkBotSpacing.controlGap)) { content() }
            }
            VStack(spacing: dp(InkBotSpacing.controlGap)) { content() }
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct FlightDetailView: View {
    let flight: TravelCards.Flight
    let asks: Set<TravelCards.Ask>
    let bookingLocked: Bool
    let onAsk: (TravelCards.Ask) -> Void
    let onOpenSite: () -> Void
    @State private var confirmingSwitch = false
    @State private var submitted = false

    private func submit(_ ask: TravelCards.Ask) {
        guard !submitted else { return }
        submitted = true
        onAsk(ask)
    }

    private var hasRules: Bool {
        !flight.carryOn.isEmpty || !flight.checkedBag.isEmpty || !flight.changeRule.isEmpty || !flight.refundRule.isEmpty
    }

    var body: some View {
        TravelDetailColumn {
            headerCard
            if !flight.segments.isEmpty { segmentsCard }
            if hasRules { rulesCard }
            if !flight.why.isEmpty || !flight.caution.isEmpty { notesCard }
            actionsSection
        }
        .background(Color(uiColor: InkBotPalette.sheetPage))
        .accessibilityIdentifier("travel.flight.sheet")
        .alert("Request this flight instead?", isPresented: $confirmingSwitch) {
            Button("Book This Flight") { submit(.book) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You already requested booking for another flight from this search. Ask Hermes to book \(flight.airline) \(flight.routeLabel) instead?")
        }
    }

    private var headerCard: some View {
        let times = TravelCards.timeRange(flight.departTime, flight.arriveTime)
        return VStack(alignment: .leading, spacing: dp(10)) {
            TravelDetailPair {
                VStack(alignment: .leading, spacing: dp(4)) {
                    Text(flight.airline + (flight.flightNumber.isEmpty ? "" : " · \(flight.flightNumber)"))
                        .font(Font.inkBot(.subheadline, weight: .semibold))
                        .foregroundStyle(Color.inkBotLabel2)
                    if !times.isEmpty {
                        Text(times)
                            .font(Font.inkBot(.title3, weight: .semibold))
                            .foregroundStyle(Color.inkBotLabel)
                    }
                    Text([flight.duration, flight.stopsLabel, flight.cabin, flight.fareTier].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(Color.inkBotLabel2)
                }
            } trailing: { alignment in
                VStack(alignment: alignment, spacing: dp(InkBotSpacing.titleGap)) {
                    Text(ShoppingCards.price(flight.price, currency: flight.currency, display: true))
                        .font(Font.inkBot(.title3, weight: .bold))
                        .foregroundStyle(Color.inkBotLabel)
                    if let was = flight.was {
                        Text(ShoppingCards.price(was, currency: flight.currency, display: true))
                            .font(Font.inkBot(.caption))
                            .strikethrough()
                            .foregroundStyle(Color.inkBotLabel2)
                    }
                    if !flight.badge.isEmpty {
                        Text(flight.badge)
                            .font(Font.inkBot(.caption, weight: .semibold))
                            .foregroundStyle(Color.inkBotTintText)
                            .padding(.horizontal, dp(8)).padding(.vertical, dp(4))
                            .background(Color.inkBotTint.opacity(0.12), in: .capsule)
                    }
                }
            }
        }
        .padding(dp(InkBotSpacing.cardInset))
        .background(Color(uiColor: InkBotPalette.sheetCard), in: .rect(cornerRadius: InkBotShape.radius(16, .card)))
    }

    private var segmentsCard: some View {
        VStack(alignment: .leading, spacing: dp(10)) {
            Text("ITINERARY").accessibilityAddTraits(.isHeader)
                .font(Font.inkBot(.subheadline, weight: .semibold))
                .foregroundStyle(Color.inkBotLabel2)
            ForEach(Array(flight.segments.enumerated()), id: \.offset) { idx, seg in
                if idx > 0 { Divider() }
                VStack(alignment: .leading, spacing: dp(4)) {
                    HStack {
                        Text("\(seg.origin) → \(seg.destination)")
                            .font(Font.inkBot(.subheadline, weight: .semibold))
                            .foregroundStyle(Color.inkBotLabel)
                        Spacer()
                        Text(seg.duration)
                            .font(Font.inkBot(.footnote))
                            .foregroundStyle(Color.inkBotLabel2)
                    }
                    let segTimes = TravelCards.timeRange(seg.departTime, seg.arriveTime)
                    let carrier = [seg.airline, seg.flightNumber].filter { !$0.isEmpty }.joined(separator: " ")
                    let segSub = [segTimes, carrier].filter { !$0.isEmpty }.joined(separator: " · ")
                    if !segSub.isEmpty {
                        Text(segSub)
                            .font(Font.inkBot(.footnote))
                            .foregroundStyle(Color.inkBotLabel2)
                    }
                    if !seg.layover.isEmpty {
                        Text(seg.layover)
                            .font(Font.inkBot(.caption, weight: .medium))
                            .foregroundStyle(Color.inkBotOrange)
                    }
                }
            }
        }
        .padding(dp(InkBotSpacing.cardInset))
        .background(Color(uiColor: InkBotPalette.sheetCard), in: .rect(cornerRadius: InkBotShape.radius(16, .card)))
    }

    /// [rich-cards] Always open: at most four short lines, the ones people open the sheet to read.
    private var rulesCard: some View {
        VStack(alignment: .leading, spacing: dp(10)) {
            Text("BAGS, CHANGES & REFUNDS")
                .font(Font.inkBot(.subheadline, weight: .semibold))
                .foregroundStyle(Color.inkBotLabel2)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: dp(8)) {
                if !flight.carryOn.isEmpty { ruleRow(icon: "bag", title: String(localized: "Carry-on"), value: flight.carryOn) }
                if !flight.checkedBag.isEmpty { ruleRow(icon: "suitcase", title: String(localized: "Checked Bag"), value: flight.checkedBag) }
                if !flight.changeRule.isEmpty { ruleRow(icon: "arrow.triangle.2.circlepath", title: "Changes", value: flight.changeRule) }
                if !flight.refundRule.isEmpty { ruleRow(icon: "arrow.uturn.backward.circle", title: String(localized: "Refunds"), value: flight.refundRule) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(dp(InkBotSpacing.cardInset))
        .background(Color(uiColor: InkBotPalette.sheetCard), in: .rect(cornerRadius: InkBotShape.radius(16, .card)))
    }

    private func ruleRow(icon: String, title: String, value: String) -> some View {
        HStack(alignment: .top, spacing: dp(10)) {
            Image(systemName: icon)
                .font(Font.inkBot(.footnote))
                .foregroundStyle(Color.inkBotTint)
                .frame(width: dp(18))
            VStack(alignment: .leading, spacing: dp(2)) {
                Text(title).font(Font.inkBot(.caption, weight: .semibold)).foregroundStyle(Color.inkBotLabel2)
                Text(value).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var notesCard: some View {
        VStack(alignment: .leading, spacing: dp(8)) {
            if !flight.why.isEmpty {
                Text("WHY IT FITS").accessibilityAddTraits(.isHeader).font(Font.inkBot(.subheadline, weight: .semibold)).foregroundStyle(Color.inkBotLabel2)
                ForEach(Array(flight.why.enumerated()), id: \.offset) { _, line in
                    Label(line, systemImage: "checkmark.circle.fill")
                        .font(Font.inkBot(.subheadline))
                        .foregroundStyle(Color.inkBotLabel)
                }
            }
            if !flight.caution.isEmpty {
                Text("THINGS TO NOTE").accessibilityAddTraits(.isHeader).font(Font.inkBot(.subheadline, weight: .semibold)).foregroundStyle(Color.inkBotOrange)
                ForEach(Array(flight.caution.enumerated()), id: \.offset) { _, line in
                    Label(line, systemImage: "exclamationmark.triangle.fill")
                        .font(Font.inkBot(.subheadline))
                        .foregroundStyle(Color.inkBotLabel)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(dp(InkBotSpacing.cardInset))
        .background(Color(uiColor: InkBotPalette.sheetCard), in: .rect(cornerRadius: InkBotShape.radius(16, .card)))
    }

    private var actionsSection: some View {
        VStack(spacing: dp(10)) {
            if asks.contains(.book) {
                Label("Booking Requested", systemImage: "checkmark.circle.fill")
                    .font(Font.inkBot(.subheadline, weight: .semibold))
                    .foregroundStyle(Color.inkBotLabel2)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, dp(12))
                    .background(Color(uiColor: InkBotPalette.sheetCard), in: .capsule)
                    .accessibilityIdentifier("travel.flight.booked")
            } else if bookingLocked {
                VStack(spacing: dp(6)) {
                    Text("Another flight from this search was already requested")
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(Color.inkBotLabel2)
                        .multilineTextAlignment(.center)
                    Button {
                        confirmingSwitch = true
                    } label: {
                        Text("Book This Flight Instead")
                            .font(Font.inkBot(.subheadline, weight: .semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .inkBotBorderedButtonStyle()
                    .disabled(submitted)
                    .accessibilityIdentifier("travel.flight.bookInstead")
                }
            } else {
                Button {
                    submit(.book)
                } label: {
                    Text("Book Flight · \(ShoppingCards.price(flight.price, currency: flight.currency, display: true))")
                        .font(Font.inkBot(.body, weight: .semibold))
                        .frame(maxWidth: .infinity)
                }
                .inkBotProminentButtonStyle()
                .disabled(submitted)
                .accessibilityIdentifier("travel.flight.book")
            }
            TravelDetailActions {
                if asks.contains(.watchPrice) {
                    Label("Watching Fare", systemImage: "bell.fill")
                        .font(Font.inkBot(.footnote, weight: .semibold))
                        .foregroundStyle(Color.inkBotLabel2)
                        .frame(maxWidth: .infinity, minHeight: dp(40))
                        .background(Color(uiColor: InkBotPalette.sheetCard), in: .capsule)
                } else {
                    Button {
                        submit(.watchPrice)
                    } label: {
                        Label("Watch Fare", systemImage: "bell")
                            .font(Font.inkBot(.subheadline, weight: .medium))
                            .frame(maxWidth: .infinity)
                    }
                    .inkBotBorderedButtonStyle()
                    .disabled(submitted)
                    .accessibilityIdentifier("travel.flight.watch")
                }
                Button {
                    onOpenSite()
                } label: {
                    Label("Open Site", systemImage: "safari")
                        .font(Font.inkBot(.subheadline, weight: .medium))
                        .frame(maxWidth: .infinity)
                }
                .inkBotBorderedButtonStyle()
                .accessibilityIdentifier("travel.flight.site")
            }
        }
    }
}
