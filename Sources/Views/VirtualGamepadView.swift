import SwiftUI
import UIKit

/// 虚拟手柄覆盖层：摇杆 + 方向键 + A/B/X/Y + L/R + START/SELECT，支持多点触控。
/// 按下/松开与摇杆事件通过 GameCoreBridge.sendInput 转发给内置原生核心；
/// 若核心尚未合并进本 IPA，可在设置中查看对接说明。
struct VirtualGamepadView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var activeButtons: Set<GamepadButton> = []
    @State private var stickOffset: CGSize = .zero

    var body: some View {
        ZStack {
            Color.black.opacity(0.12).ignoresSafeArea()
                .onTapGesture { }

            VStack(spacing: 10) {
                HStack {
                    Label("虚拟手柄", systemImage: "gamecontroller.fill")
                        .font(.caption)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: Capsule())

                    Spacer()

                    if !GameCoreBridge.isInputConnected {
                        Text("待接入内核")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.8))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.ultraThinMaterial, in: Capsule())
                    }

                    Button("隐藏") { dismiss() }
                        .font(.caption)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)

                Spacer()

                HStack(alignment: .bottom, spacing: 8) {
                    // 左侧：摇杆 + 方向键
                    VStack(spacing: 12) {
                        analogStick
                        dpad
                    }

                    Spacer(minLength: 4)

                    // 右侧：肩键 + ABXY + START/SELECT
                    VStack(spacing: 12) {
                        HStack(spacing: 8) {
                            padButton(.l2, size: 40)
                            padButton(.r2, size: 40)
                        }
                        HStack(spacing: 8) {
                            padButton(.l1, size: 40)
                            padButton(.r1, size: 40)
                        }
                        actionPad
                        HStack(spacing: 12) {
                            padButton(.select, size: 44)
                            padButton(.start, size: 44)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
    }

    // MARK: - 控件

    private var analogStick: some View {
        Circle()
            .fill(Color.white.opacity(0.22))
            .overlay(
                Circle().stroke(Color.white.opacity(0.45), lineWidth: 1)
            )
            .frame(width: 112, height: 112)
            .overlay(
                Circle()
                    .fill(Color.accentColor.opacity(0.85))
                    .frame(width: 48, height: 48)
                    .offset(stickOffset)
            )
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let maxRadius: CGFloat = 32
                        var dx = value.translation.width
                        var dy = value.translation.height
                        let distance = hypot(dx, dy)
                        if distance > maxRadius, distance > 0 {
                            dx = dx / distance * maxRadius
                            dy = dy / distance * maxRadius
                        }
                        stickOffset = CGSize(width: dx, height: dy)
                        GameCoreBridge.sendInput(
                            .stick(x: Double(dx / maxRadius), y: Double(-dy / maxRadius))
                        )
                    }
                    .onEnded { _ in
                        stickOffset = .zero
                        GameCoreBridge.sendInput(.stick(x: 0, y: 0))
                    }
            )
    }

    private var dpad: some View {
        VStack(spacing: 4) {
            padButton(.up, size: 44)
            HStack(spacing: 4) {
                padButton(.left, size: 44)
                padButton(.down, size: 44)
                padButton(.right, size: 44)
            }
        }
    }

    private var actionPad: some View {
        VStack(spacing: 4) {
            padButton(.x, size: 48)
            HStack(spacing: 4) {
                padButton(.y, size: 48)
                padButton(.a, size: 48)
                padButton(.b, size: 48)
            }
        }
    }

    private func padButton(_ button: GamepadButton, size: CGFloat) -> some View {
        let active = activeButtons.contains(button)
        return Text(button.title)
            .font(.system(size: button.title.count > 1 ? 9 : 16, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                Circle()
                    .fill(active ? Color.accentColor.opacity(0.9) : Color.white.opacity(0.24))
                    .overlay(
                        Circle().stroke(Color.white.opacity(0.45), lineWidth: 1)
                    )
            )
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in press(button) }
                    .onEnded { _ in release(button) }
            )
    }

    private func press(_ button: GamepadButton) {
        guard !activeButtons.contains(button) else { return }
        activeButtons.insert(button)
        GameCoreBridge.sendInput(.button(button, pressed: true))
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func release(_ button: GamepadButton) {
        guard activeButtons.contains(button) else { return }
        activeButtons.remove(button)
        GameCoreBridge.sendInput(.button(button, pressed: false))
    }
}
