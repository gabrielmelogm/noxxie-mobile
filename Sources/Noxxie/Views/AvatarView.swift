import NoxxieKit
import SwiftUI

struct AvatarView: View {
    @Environment(AppModel.self) private var app
    let user: User
    var size: CGFloat = 36
    var status: PresenceStatus?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let url = app.api.mediaURL(user.avatarStill ?? user.avatar) {
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        initials
                    }
                } else {
                    initials
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())

            if let status {
                Circle()
                    .fill(Theme.status(status))
                    .frame(width: size * 0.32, height: size * 0.32)
                    .overlay(Circle().stroke(Theme.background, lineWidth: 2))
            }
        }
        .accessibilityHidden(true)
    }

    private var initials: some View {
        ZStack {
            Theme.brandSoft
            Text(user.initials)
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(Theme.brand)
        }
    }
}

struct ServerIcon: View {
    @Environment(AppModel.self) private var app
    let server: Server
    var size: CGFloat = 44

    var body: some View {
        Group {
            if let url = app.api.mediaURL(server.icon) {
                AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { letters }
            } else {
                letters
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
    }

    private var letters: some View {
        ZStack {
            Theme.raised
            Text(User(id: server.id, name: server.name).initials)
                .font(.system(size: size * 0.36, weight: .semibold))
        }
    }
}
