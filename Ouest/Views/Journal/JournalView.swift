import SwiftUI

struct JournalView: View {
    let trip: Trip
    var canEdit: Bool = true
    @State private var viewModel = JournalViewModel()
    @State private var showAddEntry = false
    @State private var editingEntry: JournalEntry?
    @State private var contentAppeared = false

    var body: some View {
        Group {
            if viewModel.isLoading {
                loadingView
            } else if let failure = viewModel.loadFailure, viewModel.entries.isEmpty {
                OuestErrorState(
                    error: failure,
                    context: "the journal",
                    detail: viewModel.failureDetail,
                    onRecover: { Task { await viewModel.loadEntries(tripId: trip.id) } }
                )
            } else if viewModel.entries.isEmpty {
                emptyState
            } else {
                timelineView
            }
        }
        .navigationTitle("Journal")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if canEdit {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        HapticFeedback.light()
                        viewModel.resetForm()
                        showAddEntry = true
                    } label: {
                        Image(systemName: "plus")
                            .fontWeight(.semibold)
                            .foregroundStyle(OuestTheme.Colors.brand)
                    }
                    .accessibilityLabel("Add journal entry")
                }
            }
        }
        .sheet(isPresented: $showAddEntry) {
            AddJournalEntryView(viewModel: viewModel, trip: trip, entry: nil)
        }
        .sheet(item: $editingEntry) { entry in
            AddJournalEntryView(viewModel: viewModel, trip: trip, entry: entry)
        }
        .task {
            await viewModel.loadEntries(tripId: trip.id)
            withAnimation(OuestTheme.Anim.smooth) {
                contentAppeared = true
            }
        }
        .refreshable {
            await viewModel.loadEntries(tripId: trip.id)
        }
    }

    // MARK: - Timeline

    private var timelineView: some View {
        ScrollView {
            LazyVStack(spacing: OuestTheme.Spacing.lg) {
                ForEach(Array(viewModel.groupedEntries.enumerated()), id: \.element.date) { groupIndex, group in
                    // Date header
                    HStack {
                        Text(group.date.formatted_MMMdyyyy)
                            .font(OuestTheme.Typography.sectionTitle)
                            .foregroundStyle(OuestTheme.Colors.textSecondary)
                        Spacer()
                        Text("\(group.entries.count) \(group.entries.count == 1 ? "entry" : "entries")")
                            .font(OuestTheme.Typography.micro)
                            .foregroundStyle(OuestTheme.Colors.textSecondary)
                    }
                    .padding(.horizontal, OuestTheme.Spacing.xl)
                    .fadeSlideIn(isVisible: contentAppeared, delay: Double(groupIndex) * 0.06)

                    // Entries for this date
                    ForEach(Array(group.entries.enumerated()), id: \.element.id) { entryIndex, entry in
                        Group {
                            if canEdit {
                                Button {
                                    viewModel.populateFromEntry(entry)
                                    editingEntry = entry
                                } label: {
                                    JournalEntryCard(entry: entry)
                                }
                                .buttonStyle(.plain)
                            } else {
                                NavigationLink {
                                    JournalEntryDetailView(entry: entry)
                                } label: {
                                    JournalEntryCard(entry: entry)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .contextMenu {
                            if canEdit {
                                Button(role: .destructive) {
                                    Task {
                                        await viewModel.deleteEntry(entry)
                                        HapticFeedback.success()
                                    }
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                        .padding(.horizontal, OuestTheme.Spacing.xl)
                        .fadeSlideIn(
                            isVisible: contentAppeared,
                            delay: Double(groupIndex) * 0.06 + Double(entryIndex + 1) * 0.04
                        )
                    }
                }
            }
            .padding(.vertical, OuestTheme.Spacing.lg)
        }
    }

    // MARK: - Loading

    private var loadingView: some View {
        ScrollView {
            VStack(spacing: OuestTheme.Spacing.lg) {
                ForEach(0..<3, id: \.self) { _ in
                    SkeletonView(height: 240)
                        .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.lg))
                }
            }
            .padding(.horizontal, OuestTheme.Spacing.xl)
            .padding(.vertical, OuestTheme.Spacing.lg)
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        OuestEmptyState(
            symbol: "book",
            title: canEdit ? "Capture the trip" : "No entries yet",
            message: canEdit
                ? "Photos, thoughts, and moments from your trip land here."
                : "The trip owner hasn't added any journal entries yet."
        )
    }
}

#Preview {
    NavigationStack {
        JournalView(
            trip: Trip(
                id: UUID(), createdBy: UUID(), title: "Test Trip",
                destination: "Paris", status: .active, isPublic: false,
                createdAt: nil
            )
        )
    }
}
