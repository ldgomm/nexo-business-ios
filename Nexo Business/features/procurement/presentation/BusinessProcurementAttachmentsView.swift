//
//  BusinessProcurementAttachmentsView.swift
//  Nexo Business
//
//  Created by José Ruiz on 16/7/26.
//
import SwiftUI
import UniformTypeIdentifiers

struct BusinessProcurementAttachmentsView: View {
    @State private var viewModel: BusinessProcurementAttachmentsViewModel
    @State private var isFileImporterPresented = false
    @State private var pendingDeletion: BusinessProcurementEvidenceItem?
    @State private var importAuthorizationID: UUID?
    @State private var deletionAuthorizationID: UUID?

    init(viewModel: BusinessProcurementAttachmentsViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        List {
            if viewModel.hasLoaded { contextSection }
            messagesSection

            if viewModel.hasLoaded && viewModel.canViewEvidence {
                managementSection
                evidenceSection
            } else {
                restrictedSection
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Evidencia")
        .navigationBarTitleDisplayMode(.large)
        .task { await viewModel.loadForPresentation() }
        .refreshable { await viewModel.refreshSourceState() }
        .onChange(of: viewModel.isOriginCurrent) { _, _ in
            viewModel.invalidateOriginIfNeeded()
            retirePresentations()
        }
        .onChange(of: viewModel.authorizationID) { _, _ in retirePresentations() }
        .onDisappear {
            retirePresentations()
            viewModel.conceal()
        }
        .fileImporter(
            isPresented: $isFileImporterPresented,
            allowedContentTypes: [.pdf, .jpeg, .png]
        ) { result in
            guard let authorizationID = importAuthorizationID,
                  authorizationID == viewModel.authorizationID else { return }
            importAuthorizationID = nil
            switch result {
            case .success(let fileURL):
                Task {
                    guard authorizationID == viewModel.authorizationID, viewModel.canUploadEvidence else { return }
                    await viewModel.importAndUpload(from: fileURL)
                }
            case .failure:
                viewModel.errorMessage = "No se pudo abrir el archivo seleccionado."
                viewModel.infoMessage = nil
            }
        }
        .confirmationDialog(
            "Eliminar evidencia",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil; deletionAuthorizationID = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Eliminar evidencia", role: .destructive) {
                guard let item = pendingDeletion, let authorizationID = deletionAuthorizationID,
                      authorizationID == viewModel.authorizationID else { return }
                pendingDeletion = nil; deletionAuthorizationID = nil
                Task {
                    guard authorizationID == viewModel.authorizationID, viewModel.canDeleteEvidence else { return }
                    await viewModel.delete(item)
                }
            }
            Button("Cancelar", role: .cancel) {
                pendingDeletion = nil; deletionAuthorizationID = nil
            }
        } message: {
            Text("Esta acción solicita al servidor retirar el archivo del recurso. No se repetirá automáticamente.")
        }
    }

    private func retirePresentations() {
        isFileImporterPresented = false; importAuthorizationID = nil
        pendingDeletion = nil; deletionAuthorizationID = nil
    }

    private var contextSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Label("Evidencia del recurso", systemImage: "paperclip.circle.fill")
                    .font(.headline)

                if !viewModel.sourceDisplayName.isEmpty {
                    Text(viewModel.sourceDisplayName)
                        .font(.subheadline.weight(.semibold))
                }

                Text(viewModel.attachmentCountText)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)

                Text("La app usa únicamente las referencias devueltas por el recurso autorizado. No solicita un listado global, no muestra identificadores internos y no expone rutas ni metadatos de almacenamiento.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private var messagesSection: some View {
        if viewModel.hasLoaded, let integrityWarning = viewModel.integrityWarning {
            Section {
                Label {
                    Text(integrityWarning)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.shield.fill")
                        .foregroundStyle(.orange)
                }
            }
        }

        if let errorMessage = viewModel.errorMessage {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Label {
                        Text(errorMessage)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }

                    if viewModel.lastFailedAttachmentId != nil {
                        Button("Reintentar descarga") {
                            guard let authorizationID = viewModel.authorizationID else { return }
                            Task {
                                guard authorizationID == viewModel.authorizationID else { return }
                                await viewModel.retryLastDownload()
                            }
                        }
                        .disabled(viewModel.isDownloading || viewModel.isMutating || !viewModel.canViewEvidence)
                    }

                    if viewModel.pendingUpload != nil {
                        Button("Reintentar la misma carga") {
                            guard let authorizationID = viewModel.authorizationID else { return }
                            Task {
                                guard authorizationID == viewModel.authorizationID else { return }
                                await viewModel.uploadPendingFile()
                            }
                        }
                        .disabled(viewModel.isDownloading || viewModel.isMutating || !viewModel.canUploadEvidence)
                    }
                }
            }
        }

        if !viewModel.hasLoaded || viewModel.needsSourceRefresh {
            Section {
                Button {
                    Task { await viewModel.refreshSourceState() }
                } label: {
                    Label(
                        viewModel.isRefreshingSource
                            ? "Actualizando recurso…"
                            : "Actualizar evidencia y versión",
                        systemImage: "arrow.clockwise"
                    )
                }
                .disabled(viewModel.isRefreshingSource || !viewModel.isOriginCurrent)
            }
        }

        if let infoMessage = viewModel.infoMessage {
            Section {
                Label(infoMessage, systemImage: "checkmark.shield.fill")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var managementSection: some View {
        if viewModel.canUploadEvidence || viewModel.pendingUpload != nil {
            Section("Gestionar evidencia") {
                Button {
                    guard let authorizationID = viewModel.authorizationID, viewModel.canUploadEvidence else { return }
                    importAuthorizationID = authorizationID
                    isFileImporterPresented = true
                } label: {
                    Label("Adjuntar PDF o imagen", systemImage: "paperclip.badge.ellipsis")
                }
                .disabled(viewModel.isDownloading || viewModel.isMutating || !viewModel.canUploadEvidence)

                if viewModel.isUploading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Adjuntando evidencia…")
                            .foregroundStyle(.secondary)
                    }
                }

                Text("La selección se valida localmente y el servidor vuelve a comprobar permisos, organización, tipo, tamaño y versión del recurso.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var evidenceSection: some View {
        Section("Archivos autorizados") {
            if viewModel.evidenceItems.isEmpty {
                ContentUnavailableView(
                    "Sin evidencia adjunta",
                    systemImage: "paperclip",
                    description: Text("Este recurso no contiene referencias de archivos autorizadas.")
                )
            } else {
                ForEach(viewModel.evidenceItems) { item in
                    evidenceRow(item)
                }
            }

            Text("Solo se aceptan descargas y cargas PDF, JPEG o PNG de hasta 10 MB. El servidor conserva la evidencia original y aplica el aislamiento por organización.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func evidenceRow(
        _ item: BusinessProcurementEvidenceItem
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(item.displayName, systemImage: "doc.text.fill")
                .font(.subheadline.weight(.semibold))

            if let file = viewModel.downloadedFile(for: item) {
                Text(file.fileName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                ShareLink(item: file.localURL) {
                    Label("Compartir archivo verificado", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!viewModel.hasLoaded || viewModel.isDownloading || viewModel.isMutating)
            } else {
                Button {
                    guard let authorizationID = viewModel.authorizationID else { return }
                            Task {
                                guard authorizationID == viewModel.authorizationID else { return }
                                await viewModel.download(item)
                            }
                } label: {
                    HStack(spacing: 9) {
                        if viewModel.isDownloading(item) {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.down.doc")
                        }
                        Text(
                            viewModel.isDownloading(item)
                                ? "Descargando…"
                                : "Descargar de forma segura"
                        )
                        .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.isDownloading || viewModel.isMutating || !viewModel.canViewEvidence)
            }

            if viewModel.canDeleteEvidence {
                Button(role: .destructive) {
                    guard let authorizationID = viewModel.authorizationID, viewModel.canDeleteEvidence else { return }
                    deletionAuthorizationID = authorizationID
                    pendingDeletion = item
                } label: {
                    HStack(spacing: 9) {
                        if viewModel.isDeleting(item) {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "trash")
                        }
                        Text(viewModel.isDeleting(item) ? "Eliminando…" : "Eliminar evidencia")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(!viewModel.hasLoaded || viewModel.isDownloading || viewModel.isMutating)
            }
        }
        .padding(.vertical, 4)
    }

    private var restrictedSection: some View {
        Section {
            ContentUnavailableView(
                viewModel.isAccessDenied ? "Acceso restringido" : "Consulta de evidencia pendiente",
                systemImage: "lock.shield.fill",
                description: Text(viewModel.isOriginCurrent
                    ? "Actualiza el recurso para comprobar el acceso a su evidencia."
                    : "Vuelve al recurso de origen y actualízalo antes de consultar la evidencia.")
            )
        }
    }
}
