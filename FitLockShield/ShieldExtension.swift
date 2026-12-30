import Foundation
import ManagedSettings
import ManagedSettingsUI
import UIKit

final class ShieldExtension: ShieldConfigurationDataSource {
    private static let shieldIcon: UIImage? = {
        guard let url = Bundle(for: ShieldExtension.self).url(forResource: "FitLockMark", withExtension: "png"),
              let source = UIImage(contentsOfFile: url.path) else { return nil }
        // An explicit 80pt / 240px image avoids upscaling a small default SF Symbol.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        return UIGraphicsImageRenderer(size: CGSize(width: 80, height: 80), format: format).image { _ in
            let bounds = CGRect(x: 0, y: 0, width: 80, height: 80)
            UIBezierPath(roundedRect: bounds, cornerRadius: 18).addClip()
            source.draw(in: bounds)
        }.withRenderingMode(.alwaysOriginal)
    }()

    private func shield() -> ShieldConfiguration {
        let state: FitLockState?
        do { state = try SharedStore.snapshot() }
        catch {
            NSLog("FitLock shield wallet read: %@", error.localizedDescription)
            state = nil
        }
        let balance = state?.ledger.balance(at: Date()) ?? 0
        let forest = UIColor(red: 0.16, green: 0.34, blue: 0.27, alpha: 1)
        let message = state == nil
            ? "Your balance is unavailable here. Open FitLock to check your credits."
            : balance < 60 ? "No full minutes left. Move or stand to earn more, or check your Health credits."
            : "You have \(Int(balance / 60)) min. Take a break or choose more time?"
        return ShieldConfiguration(
            backgroundBlurStyle: .systemThinMaterialLight,
            backgroundColor: UIColor(red: 0.96, green: 0.96, blue: 0.92, alpha: 1),
            icon: Self.shieldIcon,
            title: .init(text: "A little movement.\nA little screen time.", color: forest),
            // ShieldConfiguration has no spacing API; a leading line adds separation.
            subtitle: .init(text: "\n" + message, color: .darkGray),
            primaryButtonLabel: .init(text: balance < 60 ? "Open FitLock" : "Unlock", color: .white),
            primaryButtonBackgroundColor: forest
        )
    }
    override func configuration(shielding application: Application) -> ShieldConfiguration { shield() }
    override func configuration(shielding application: Application, in category: ActivityCategory) -> ShieldConfiguration { shield() }
    override func configuration(shielding webDomain: WebDomain) -> ShieldConfiguration { shield() }
    override func configuration(shielding webDomain: WebDomain, in category: ActivityCategory) -> ShieldConfiguration { shield() }
}
