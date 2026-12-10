import SwiftUI

// Meta-only Settings rows (registration with the Meta AI app, setup help),
// shown under the brand list when Meta glasses are picked.

struct MetaGlassesSettingsSection: View {
    @ObservedObject var meta: MetaGlasses
    let accentColor: Color
    @State private var showInstructions = false

    var body: some View {
        Section {
            // Device row
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(accentColor.opacity(0.15))
                        .frame(width: 36, height: 36)
                    Image(systemName: "eyeglasses")
                        .font(.system(size: 18))
                        .foregroundStyle(accentColor)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(meta.glassesName)
                        .font(.body)
                    Text("Stream: \(meta.connectionStatus.label)")
                        .font(.caption)
                        .foregroundStyle(meta.connectionStatus.isConnected ? .green : accentColor)
                }

                Spacer()

                if meta.hasActiveDevice {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text("Paired")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }
            }
            .padding(.vertical, 2)

            // Registration status
            HStack(spacing: 14) {
                settingIcon("person.badge.key", color: .mint)
                Text("Registration")
                Spacer()
                Text(meta.isRegistered ? "Registered" : "Not Registered")
                    .font(.subheadline)
                    .foregroundStyle(meta.isRegistered ? .green : accentColor)
            }

            // Connect button
            if !meta.isRegistered {
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    Task { await meta.register() }
                } label: {
                    HStack(spacing: 14) {
                        settingIcon("link.circle.fill", color: accentColor)
                        Text("Connect Glasses via Meta AI")
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "arrow.up.right.square")
                            .font(.subheadline)
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            // Setup instructions
            Button {
                showInstructions = true
            } label: {
                HStack(spacing: 14) {
                    settingIcon("book.closed.fill", color: .indigo)
                    Text("Setup Instructions")
                        .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
        } header: {
            Label("Meta Ray-Ban Glasses", systemImage: "eyeglasses")
                .textCase(nil)
                .font(.subheadline.weight(.semibold))
        } footer: {
            if !meta.connectionStatus.isConnected {
                if !meta.isRegistered {
                    Text("Tap 'Connect Glasses via Meta AI' to register. This will open the Meta AI app for approval.")
                } else {
                    Text("Registered but stream not active. Make sure glasses are powered on with hinges open, and Developer Mode is enabled.")
                }
            } else {
                Text("Pair your Meta Ray-Ban smart glasses to use their camera as a live video source.")
            }
        }
        .sheet(isPresented: $showInstructions) {
            MetaGlassesInstructionsView()
        }
    }

    private func settingIcon(_ name: String, color: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(color.opacity(0.15))
                .frame(width: 30, height: 30)
            Image(systemName: name)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(color)
        }
    }
}

// MARK: - Setup instructions sheet

struct MetaGlassesInstructionsView: View {
    @Environment(\.dismiss) private var dismiss
    private let accentColor = Color(red: 232/255, green: 123/255, blue: 53/255)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // Header
                    HStack(spacing: 16) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(accentColor.opacity(0.15))
                                .frame(width: 56, height: 56)
                            Image(systemName: "eyeglasses")
                                .font(.system(size: 28))
                                .foregroundStyle(accentColor)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Meta Ray-Ban Setup")
                                .font(.title2.bold())
                            Text("Developer Mode Configuration")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.bottom, 4)

                    Divider()

                    // Prerequisites
                    sectionHeader("Prerequisites", icon: "checkmark.circle")
                    bulletPoint("Meta Ray-Ban Smart Glasses or Ray-Ban Display glasses")
                    bulletPoint("Meta AI app installed on this iPhone")
                    bulletPoint("Glasses paired and connected via Meta AI app")
                    linkButton("Download Meta AI App", url: "https://apps.apple.com/app/meta-ai/id1662457680")

                    Divider()

                    // Step-by-step
                    sectionHeader("Step 1: Pair Your Glasses", icon: "wave.3.right")
                    stepView(1, "Open the Meta AI app on your iPhone")
                    stepView(2, "Sign in with your Meta account")
                    stepView(3, "Follow the in-app pairing flow to connect your glasses via Bluetooth")
                    stepView(4, "Update the glasses' own software: Meta AI → Devices → your glasses → Settings → software update")

                    Divider()

                    sectionHeader("Step 2: Verify Your Identity", icon: "person.badge.shield.checkmark")
                    stepView(5, "Since 9 Dec 2026, Meta checks your ID before you can use Developer Mode.")
                    stepView(6, "Sign in to the Wearables Developer Center with a Managed Meta Account (work.meta.com).")
                    stepView(7, "Go to Team → Verification → Verify my identity.")
                    stepView(8, "Persona runs the check. Have a photo ID ready and take a selfie. It usually takes a few minutes.")
                    linkButton("Wearables Developer Center", url: "https://wearables.developer.meta.com/")

                    Divider()

                    sectionHeader("Step 3: Connect Your Meta Account", icon: "link")
                    stepView(9, "In the Developer Center, go to Team → Members.")
                    stepView(10, "On your own row, under Meta account, click Connect.")
                    stepView(11, "Enter the email of the Meta account signed in to the Meta AI app (the one paired with your glasses). Click Get link.")
                    stepView(12, "Open the link while logged in to that Meta account and accept. Your row then shows Connected.")

                    Divider()

                    sectionHeader("Step 4: Enable Developer Mode", icon: "wrench.and.screwdriver")
                    stepView(13, "In the Meta AI app, go to:\nSettings → Your glasses → Developer Mode")
                    stepView(14, "Toggle Developer Mode ON")
                    stepView(15, "Restart your glasses:\n• Hold the button for 15 seconds to power off\n• Press the button to power back on")

                    Divider()

                    sectionHeader("Step 5: Connect in VisionClaude", icon: "eyeglasses")
                    stepView(16, "Return to VisionClaude")
                    stepView(17, "Go to Settings → Glasses → pick Meta (Ray-Ban / Oakley)")
                    stepView(18, "Tap \"Connect\" — VisionClaude will register with Meta AI")
                    stepView(19, "You may be redirected to the Meta AI app to approve the connection — tap Allow")
                    stepView(20, "Once connected, the camera feed from your glasses will appear in VisionClaude")

                    Divider()

                    sectionHeader("Troubleshooting", icon: "questionmark.circle")
                    bulletPoint("No device found: Make sure glasses are powered on with hinges open")
                    bulletPoint("Stream won't start: Check Developer Mode is ON in Meta AI app")
                    bulletPoint("Developer Mode missing or not authorized: Verify your ID and connect your Meta account in the Developer Center (Steps 2 and 3)")
                    bulletPoint("Glasses need update: The glasses' own software is out of date, not the app. Meta AI → Devices → your glasses → Settings → software update")
                    bulletPoint("Connection lost: Close and reopen VisionClaude, or restart glasses")
                    linkButton("DAT Developer Docs", url: "https://wearables.developer.meta.com/docs/develop/")
                    linkButton("Community Forum", url: "https://github.com/facebook/meta-wearables-dat-ios/discussions")

                    Spacer(minLength: 40)
                }
                .padding(20)
            }
            .navigationTitle("Ray-Ban Setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    private func sectionHeader(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.headline)
            .foregroundStyle(accentColor)
    }

    private func bulletPoint(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "circle.fill")
                .font(.system(size: 5))
                .foregroundStyle(accentColor)
                .padding(.top, 7)
            Text(text)
                .font(.body)
        }
        .padding(.leading, 4)
    }

    private func stepView(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle()
                    .fill(accentColor)
                    .frame(width: 28, height: 28)
                Text("\(number)")
                    .font(.caption.bold())
                    .foregroundStyle(.white)
            }
            Text(text)
                .font(.body)
        }
        .padding(.leading, 4)
    }

    private func linkButton(_ title: String, url: String) -> some View {
        Link(destination: URL(string: url)!) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.right.square")
                Text(title)
            }
            .font(.subheadline)
            .foregroundStyle(accentColor)
        }
        .padding(.leading, 18)
    }
}
