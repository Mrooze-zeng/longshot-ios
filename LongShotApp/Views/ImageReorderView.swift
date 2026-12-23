import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 图片预览与手指拖拽排序视图：直接在图片查看画布上按住拖动即可调整拼接顺序，无需进入列表排序页
struct ImageReorderView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var draggedItem: AppState.SelectedStitchImage?
    @State private var useSingleColumn = false

    private var columns: [GridItem] {
        useSingleColumn
            ? [GridItem(.flexible(), spacing: 12)]
            : [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
    }

    var body: some View {
        @Bindable var state = appState

        NavigationStack {
            VStack(spacing: 0) {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(Array(state.pendingReorderImages.enumerated()), id: \.element.id) { index, item in
                            imageCard(index: index, item: item)
                                .onDrag {
                                    draggedItem = item
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    return NSItemProvider(object: item.id.uuidString as NSString)
                                }
                                .onDrop(
                                    of: [UTType.text],
                                    delegate: ImageDropDelegate(
                                        targetItem: item,
                                        items: $state.pendingReorderImages,
                                        draggedItem: $draggedItem
                                    )
                                )
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }
                .background(Color(.systemGroupedBackground))

                VStack(spacing: 0) {
                    Divider()
                    Button {
                        let images = state.pendingReorderImages.map(\.cgImage)
                        dismiss()
                        Task {
                            await appState.stitchOrderedImages(images)
                        }
                    } label: {
                        Label("开始智能拼接（\(state.pendingReorderImages.count) 张）", systemImage: "wand.and.stars")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(state.pendingReorderImages.isEmpty)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
                .background(.bar)
            }
            .navigationTitle("按住图片拖动排序（\(state.pendingReorderImages.count)）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") {
                        state.pendingReorderImages = []
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                            useSingleColumn.toggle()
                        }
                    } label: {
                        Image(systemName: useSingleColumn ? "square.grid.2x2" : "rectangle.grid.1x2")
                    }
                    .accessibilityLabel(useSingleColumn ? "切换双列" : "切换大图")
                }
            }
        }
    }

    @ViewBuilder
    private func imageCard(index: Int, item: AppState.SelectedStitchImage) -> some View {
        let isDragging = draggedItem?.id == item.id

        ZStack(alignment: .top) {
            Image(uiImage: item.previewImage)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(isDragging ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: isDragging ? 2.5 : 1)
                )
                .shadow(color: .black.opacity(isDragging ? 0.22 : 0.08), radius: isDragging ? 10 : 4, y: 2)

            HStack {
                Text("\(index + 1)")
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Color.accentColor, in: Circle())
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)

                Spacer()

                Button {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.8)) {
                        appState.pendingReorderImages.removeAll { $0.id == item.id }
                        if appState.pendingReorderImages.isEmpty {
                            dismiss()
                        }
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 22))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.55))
                }
            }
            .padding(8)
        }
        .scaleEffect(isDragging ? 0.96 : 1.0)
        .opacity(isDragging ? 0.72 : 1.0)
        .animation(.spring(response: 0.22, dampingFraction: 0.78), value: isDragging)
    }
}

private struct ImageDropDelegate: DropDelegate {
    let targetItem: AppState.SelectedStitchImage
    @Binding var items: [AppState.SelectedStitchImage]
    @Binding var draggedItem: AppState.SelectedStitchImage?

    func dropEntered(info: DropInfo) {
        guard let dragged = draggedItem,
              dragged.id != targetItem.id,
              let fromIndex = items.firstIndex(where: { $0.id == dragged.id }),
              let toIndex = items.firstIndex(where: { $0.id == targetItem.id }) else {
            return
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
            items.move(
                fromOffsets: IndexSet(integer: fromIndex),
                toOffset: toIndex > fromIndex ? toIndex + 1 : toIndex
            )
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggedItem = nil
        return true
    }
}
