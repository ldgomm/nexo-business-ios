import SwiftUI

struct BusinessWorkforceSurfaceView: View {
    @ObservedObject private var attendance: MyAttendanceViewModel
    let employeeId: String

    init(attendance: MyAttendanceViewModel, employeeId: String) {
        self.attendance = attendance
        self.employeeId = employeeId
    }

    var body: some View {
        Group {
            switch attendance.state {
            case .idle:
                ProgressView().task { await attendance.load(employeeId: employeeId) }
            case .loading:
                ProgressView("Loading attendance")
            case .failed(let message):
                VStack(spacing: 8) {
                    Image(systemName: "clock.badge.exclamationmark")
                    Text("Attendance unavailable").font(.headline)
                    Text(message).foregroundStyle(.secondary)
                }
            case .loaded(let snapshot):
                List {
                    Section("Attendance") {
                        ForEach(snapshot.attendance) { record in
                            LabeledContent(WorkforceStatusPresentation.label(for: record.lifecycle), value: record.workedDurationMinutes)
                        }
                    }
                    if snapshot.pendingDecisionCount > 0 {
                        Section("Pending") { Text(snapshot.pendingDecisionCount, format: .number) }
                    }
                }
            }
        }
        .navigationTitle("Workforce")
    }
}
