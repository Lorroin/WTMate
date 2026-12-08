import UIKit
import UniformTypeIdentifiers

/// 分享扩展：从抖音/快手/小红书等 App 的分享面板直接把链接丢进来
final class ShareViewController: UIViewController {

    private let card = UIView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let linkLabel = UILabel()
    private let openButton = UIButton(type: .system)
    private let doneButton = UIButton(type: .system)
    private let spinner = UIActivityIndicatorView(style: .medium)

    /// 空态时把「打开 App」按钮的高度压成 0，避免留一块 46pt 空白
    private var openButtonHeight: NSLayoutConstraint?

    override func viewDidLoad() {
        super.viewDidLoad()

        // Share Extension 的容器高度由 preferredContentSize 决定。
        // 不设的话在部分 iOS 版本上会被拉成半屏或只剩一条。
        preferredContentSize = CGSize(width: 0, height: 300)

        setupUI()
        collectInput { [weak self] text in
            guard let self else { return }
            if !text.isEmpty {
                // 双通道：App Group（有授权时生效）+ 剪贴板（无签名 / 无 App Group 时的兜底）
                AppGroup.pushShareLink(text)
                // 带上自定义类型再写剪贴板：主 App 读到这个标记就知道
                // 这次是用户主动分享的，不该被"自动解析剪贴板"的开关拦住
                UIPasteboard.general.items = [[
                    "public.utf8-plain-text": text,
                    AppGroup.shareMarkerType: "1"
                ]]
            }
            self.apply(text: text)
        }
    }

    // MARK: - 输入收集

    private func collectInput(completion: @escaping (String) -> Void) {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem], !items.isEmpty else {
            completion("")
            return
        }

        let group = DispatchGroup()
        let lock = NSLock()
        var found: [String] = []

        func append(_ s: String?) {
            guard let s, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            lock.lock()
            found.append(s)
            lock.unlock()
        }

        for item in items {
            append(item.attributedContentText?.string)

            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    group.enter()
                    provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { data, _ in
                        defer { group.leave() }
                        if let u = data as? URL { append(u.absoluteString) }
                        else if let u = data as? NSURL { append(u.absoluteString) }
                        else if let d = data as? Data { append(String(data: d, encoding: .utf8)) }
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    group.enter()
                    provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { data, _ in
                        defer { group.leave() }
                        if let t = data as? String { append(t) }
                        else if let d = data as? Data { append(String(data: d, encoding: .utf8)) }
                    }
                }
            }
        }

        group.notify(queue: .main) {
            // DispatchGroup 已完成全部任务，此时读 found 是安全的
            let best = found.first(where: { $0.contains("http") }) ?? found.first ?? ""
            completion(best)
        }
    }

    // MARK: - UI

    private func setupUI() {
        // 不能用 .clear：Share Extension 的容器会透出底下的分享面板，
        // 在浅色/深色模式下都可能显示成一片异常底色。
        view.backgroundColor = .systemBackground

        card.backgroundColor = .secondarySystemBackground
        card.layer.cornerRadius = 20
        card.layer.cornerCurve = .continuous
        card.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(card)

        iconView.image = UIImage(systemName: "arrow.down.to.line.compact")
        iconView.tintColor = .white
        iconView.contentMode = .scaleAspectFit
        iconView.backgroundColor = UIColor(red: 0.36, green: 0.30, blue: 0.92, alpha: 1)
        iconView.layer.cornerRadius = 13
        iconView.layer.cornerCurve = .continuous
        iconView.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(iconView)

        titleLabel.text = "正在读取链接…"
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLabel.numberOfLines = 1
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(titleLabel)

        linkLabel.text = ""
        linkLabel.font = .systemFont(ofSize: 12)
        linkLabel.textColor = .secondaryLabel
        linkLabel.numberOfLines = 3
        linkLabel.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(linkLabel)

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.startAnimating()
        card.addSubview(spinner)

        // iOS 15 起 UIButton 默认走 Configuration，会盖掉 setTitle/backgroundColor。
        // 置空回到老式外观，下面这些设置才生效。
        openButton.configuration = nil
        openButton.setTitle("打开无痕下载", for: .normal)
        openButton.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        openButton.setTitleColor(.white, for: .normal)
        openButton.backgroundColor = UIColor(red: 0.36, green: 0.30, blue: 0.92, alpha: 1)
        openButton.layer.cornerRadius = 13
        openButton.layer.cornerCurve = .continuous
        openButton.addTarget(self, action: #selector(openHost), for: .touchUpInside)
        openButton.isHidden = true
        openButton.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(openButton)

        doneButton.configuration = nil
        doneButton.setTitle("完成", for: .normal)
        doneButton.titleLabel?.font = .systemFont(ofSize: 15)
        doneButton.setTitleColor(.secondaryLabel, for: .normal)
        doneButton.addTarget(self, action: #selector(finish), for: .touchUpInside)
        doneButton.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(doneButton)

        let height = openButton.heightAnchor.constraint(equalToConstant: 46)
        openButtonHeight = height

        NSLayoutConstraint.activate([
            card.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            card.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor),

            iconView.topAnchor.constraint(equalTo: card.topAnchor, constant: 18),
            iconView.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            iconView.widthAnchor.constraint(equalToConstant: 44),
            iconView.heightAnchor.constraint(equalToConstant: 44),

            titleLabel.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -44),

            spinner.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -18),
            spinner.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),

            linkLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 14),
            linkLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            linkLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -18),

            openButton.topAnchor.constraint(equalTo: linkLabel.bottomAnchor, constant: 16),
            openButton.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            openButton.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -18),
            height,

            doneButton.topAnchor.constraint(equalTo: openButton.bottomAnchor, constant: 8),
            doneButton.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            doneButton.heightAnchor.constraint(equalToConstant: 30),
            doneButton.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12)
        ])
    }

    private func apply(text: String) {
        spinner.stopAnimating()
        spinner.isHidden = true

        if text.isEmpty {
            titleLabel.text = "没有读到链接"
            linkLabel.text = "请在分享面板里选中一条作品链接或分享文案后重试。"
            openButton.isHidden = true
            openButtonHeight?.constant = 0
        } else {
            titleLabel.text = "已拿到分享内容"
            linkLabel.text = text.count > 160 ? String(text.prefix(160)) + "…" : text
            openButton.isHidden = false
            openButtonHeight?.constant = 46
        }
    }

    // MARK: - 动作

    @objc private func openHost() {
        guard let ctx = extensionContext, let url = URL(string: "wtmate://parse") else {
            finish()
            return
        }
        ctx.open(url) { [weak self] ok in
            guard let self else { return }
            if !ok {
                // Share Extension 里 open 常常被拒。内容已经写进剪贴板了，
                // 直接把按钮改成「回主 App 自动读取」的提示，让用户手动切过去。
                DispatchQueue.main.async {
                    self.openButton.setTitle("已复制，切回 WTMate 即可自动解析", for: .normal)
                    self.openButton.backgroundColor = .systemGreen
                    self.openButton.isEnabled = false
                }
            }
        }
    }

    @objc private func finish() {
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
}
