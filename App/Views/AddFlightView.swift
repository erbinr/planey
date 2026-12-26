import PhotosUI
import PlaneyCore
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
import VisionKit

struct AddFlightView: View {
    let profile: UserProfile
    var onAdded: (Flight) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var number = ""
    @State private var date = Date.now
    @State private var from: Airport?
    @State private var to: Airport?
    @State private var photo: PhotosPickerItem?
    @State private var importing = false
    @State private var scanning = false
    @State private var error: String?
    @State private var searching = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Con tu tarjeta de embarque") {
                    if DataScannerViewController.isSupported { Button("Escanear con la cámara", systemImage: "camera.viewfinder") { scanning = true } }
                    PhotosPicker(selection: $photo, matching: .images) { Label("Elegir una foto o captura", systemImage: "photo") }
                    Button("Abrir PDF o tarjeta de Wallet", systemImage: "doc") { importing = true }
                }
                Section {
                    TextField("Número de vuelo (IB 3166)", text: $number).textInputAutocapitalization(.characters).autocorrectionDisabled()
                    DatePicker("Fecha de salida", selection: $date, displayedComponents: .date)
                    NavigationLink { AirportPicker(selection: $from) } label: { LabeledContent("Origen", value: from.map { "\($0.displayCity), \($0.iata)" } ?? "Automático") }
                    NavigationLink { AirportPicker(selection: $to) } label: { LabeledContent("Destino", value: to.map { "\($0.displayCity), \($0.iata)" } ?? "Automático") }
                } header: { Text("A mano") } footer: { Text("Si dejas la ruta en automático la busco con el número y la fecha.") }
                if let error { Text(error).foregroundStyle(Theme.bad) }
            }
            .scrollContentBackground(.hidden).background(Theme.mist)
            .navigationTitle("Añadir vuelo").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if searching { ProgressView() } else { Button("Añadir") { Task { await add() } }.disabled(FlightNumber(number) == nil) }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .image, UTType("com.apple.pkpass") ?? .data]) { result in
                if case .success(let url) = result { finish(PassFile.importFile(url, into: profile, context: context)) }
            }
            .onChange(of: photo) { _, item in
                Task {
                    guard let data = try? await item?.loadTransferable(type: Data.self) else { return }
                    finish(PassFile.importData(data, name: "foto", kind: .image, into: profile, context: context))
                }
            }
            .fullScreenCover(isPresented: $scanning) {
                ScannerScreen { payload, format in
                    scanning = false
                    guard let p = BoardingPassParser.parse(payload, reference: .now) else { error = "Ese código no es de una tarjeta de embarque."; return }
                    finish(PassFile.store([ScannedPass(data: p, format: format, original: nil, originalName: nil)], into: profile, context: context))
                }
            }
        }
    }

    private func finish(_ flights: [Flight]) {
        guard let first = flights.first else { error = "No he encontrado una tarjeta de embarque ahí."; return }
        dismiss()
        onAdded(first)
    }

    private func add() async {
        guard let n = FlightNumber(number) else { return }
        error = nil; searching = true
        defer { searching = false }
        let day = LocalDate(date, in: .current)
        if let from, let to {
            guard from.iata != to.iata else { error = "El origen y el destino son el mismo aeropuerto."; return }
            finish(FlightStore.upsert([FlightDraft(number: n, from: from.iata, to: to.iata, day: day, source: .manual)], into: profile, context: context))
            try? context.save()
            return
        }
        do {
            guard let s = try await FlightData.status(n, on: day, from: from?.iata ?? "", to: to?.iata ?? "", maxAge: 3600), !s.arrival.airport.isEmpty else {
                error = "No encuentro la ruta de ese vuelo en esa fecha. Indica origen y destino."
                return
            }
            let flights = FlightStore.upsert([FlightDraft(number: n, from: s.departure.airport, to: s.arrival.airport, day: day,
                                                          departure: s.departure.scheduled, arrival: s.arrival.scheduled, source: .manual)], into: profile, context: context)
            flights.first?.snapshot = s
            flights.first?.snapshotAt = .now
            try? context.save()
            finish(flights)
        } catch { self.error = error.localizedDescription }
    }
}

struct AirportPicker: View {
    @Binding var selection: Airport?
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        List(AirportDatabase.shared.search(query)) { a in
            Button { selection = a; dismiss() } label: {
                HStack {
                    Text(a.iata).font(.cockpit(17)).frame(width: 52, alignment: .leading)
                    VStack(alignment: .leading) { Text(a.displayCity); Text(a.name).font(.caption).foregroundStyle(.secondary) }
                }
            }.foregroundStyle(Theme.ink)
        }
        .overlay { if query.isEmpty { ContentUnavailableView("Busca por ciudad, nombre o código", systemImage: "magnifyingglass") } }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Lisboa, LIS…").navigationTitle("Aeropuerto")
        .toolbar { if selection != nil { Button("Quitar") { selection = nil; dismiss() } } }
    }
}

private struct ScannerScreen: View {
    var onCode: (String, BarcodeFormat) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Scanner(onCode: onCode).ignoresSafeArea()
            .overlay(alignment: .top) { Text("Apunta al código de la tarjeta").padding(10).background(.thinMaterial, in: .capsule).padding(.top, 20) }
            .overlay(alignment: .bottom) { Button { dismiss() } label: { Text("Cancelar").foregroundStyle(Theme.mist) }.buttonStyle(.borderedProminent).padding(30) }
    }
}

private struct Scanner: UIViewControllerRepresentable {
    var onCode: (String, BarcodeFormat) -> Void
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let c = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.aztec, .qr, .pdf417, .dataMatrix])], isHighlightingEnabled: true)
        c.delegate = context.coordinator
        return c
    }
    func updateUIViewController(_ c: DataScannerViewController, context: Context) { try? c.startScanning() }
    static func dismantleUIViewController(_ c: DataScannerViewController, coordinator: Coordinator) { c.stopScanning() }
    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String, BarcodeFormat) -> Void
        private var done = false
        init(onCode: @escaping (String, BarcodeFormat) -> Void) { self.onCode = onCode }
        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !done, case .barcode(let b)? = items.first, let s = b.payloadStringValue, let f = BarcodeFormat(vision: b.observation.symbology) else { return }
            done = true
            onCode(s, f)
        }
    }
}
