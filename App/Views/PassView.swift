import PDFKit
import PlaneyCore
import SwiftUI

/// Tarjeta a pantalla completa, legible sin conexión y con el brillo al máximo mientras está abierta.
struct PassView: View {
    let pass: BoardingPass, flight: Flight
    @Environment(\.dismiss) private var dismiss
    @State private var brightness: CGFloat?
    @State private var showingOriginal = false

    var body: some View {
        let s = flight.status
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(flight.from).font(.figure(.largeTitle, .bold))
                        Spacer(); Image(systemName: "airplane"); Spacer()
                        Text(flight.to).font(.figure(.largeTitle, .bold))
                    }
                    Text(pass.passenger).font(.title3)
                    Grid(horizontalSpacing: 28) {
                        GridRow { cell("Puerta", s.departure.gate); cell("Asiento", pass.seat); cell("Secuencia", pass.sequence); cell("Salida", flight.timeKnown ? flight.bestDeparture.clock(flight.fromZone) : nil) }
                    }
                    if let image = BarcodeFormat(rawValue: pass.format)?.image(pass.payload) {
                        Image(uiImage: image).interpolation(.none).resizable().scaledToFit().frame(maxWidth: 300)
                            .padding(20).background(.white, in: .rect(cornerRadius: 16)).accessibilityLabel("Código de embarque")
                    } else if let original { original } else { Text("No puedo dibujar este tipo de código.") }
                    Text("\(flight.flightNumber.spaced) · \(flight.bestDeparture.dayLabel(flight.fromZone))").font(.footnote)
                }
                .padding(24).foregroundStyle(.black)
            }
            .background(.white)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } }
                if pass.original != nil, pass.originalName?.lowercased().hasSuffix("pkpass") != true {
                    ToolbarItem(placement: .primaryAction) { Button("Original") { showingOriginal = true } }
                }
            }
            .sheet(isPresented: $showingOriginal) { original }
        }
        .environment(\.colorScheme, .light)
        .onAppear { brightness = UIScreen.main.brightness; UIScreen.main.brightness = 1; UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { if let brightness { UIScreen.main.brightness = brightness }; UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var original: AnyView? {
        guard let data = pass.original else { return nil }
        if let image = UIImage(data: data) { return AnyView(Image(uiImage: image).resizable().scaledToFit()) }
        if let doc = PDFDocument(data: data) { return AnyView(PDFPreview(document: doc).frame(minHeight: 480)) }
        return nil
    }
    private func cell(_ label: String, _ value: String?) -> some View {
        VStack { Text(label).font(.caption).opacity(0.6); Text(value ?? "—").font(.figure(.title3, .bold)) }
    }
}

private struct PDFPreview: UIViewRepresentable {
    let document: PDFDocument
    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.document = document
        return v
    }
    func updateUIView(_ view: PDFView, context: Context) {}
}
