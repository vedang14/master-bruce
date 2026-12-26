import Foundation

/// What a press, a key or a field would do, judged by its words. The best that can be done from outside an app: a label can
/// be in another language, or say nothing at all. So this makes accidents unlikely; it is no guarantee.
extension Picker {
    // Without \b around them: Chinese and Japanese have no spaces.
    private static let costly = [
        #"\b(buy|pay|purchase|book (now|it|this|flight|trip|ticket)|reserve|check ?out|payment|place (your |my |an )?(order|bid)|(order|bid|subscribe|donate|upgrade) now|(submit|confirm|complete|finish)( your| my| the| and)* (order|purchase|booking|payment|transfer)|1-click|one-click order|subscribe (and|&) pay|(start|begin|confirm|get|buy) (my |your |a |the )?(paid |premium )?(subscription|membership|plan)|start (my |your )?(free )?trial|transfer|bid|donate|withdraw|send (money|payment)|add funds|top ?up)\b"#,
        // German, French, Spanish, Italian, Portuguese, Dutch
        #"\b(kaufen|jetzt kaufen|bezahlen|zahlen|zahlungspflichtig|bestellen|buchen|überweisen|zur kasse|kasse|acheter|payer|commander|réserver|paiement|virement|comprar|pagar|realizar pedido|reservar|pago|transferir|acquista|compra|paga|ordina|prenota|pagamento|bonifico|finalizar (a )?compra|encomendar|kopen|betalen|afrekenen|boeken)\b"#,
        "购买|支付|付款|下单|结账|购入|購入|注文|支払|予約する|구매|결제|주문|खरीद|भुगतान|купить|оплатить|заказать|اشتر|ادفع|الدفع",
    ]
    private static let lossy = [
        #"\b(delete|erase|remove account|remove|send|publish|post|tweet|submit|confirm|unsubscribe|sign out|log ?out|deactivate|close account|cancel (my |the |your )?(order|booking|subscription|membership|account|reservation)|authori[sz]e|approve|accept (and|&)|merge|force push|deploy|revoke|share now|i agree|agree (and|&))\b"#,
        #"\b(löschen|entfernen|senden|absenden|veröffentlichen|bestätigen|abmelden|supprimer|effacer|envoyer|publier|confirmer|se déconnecter|eliminar|borrar|enviar|publicar|confirmar|cerrar sesión|elimina|cancella|invia|pubblica|conferma|excluir|apagar|verwijderen|verzenden|versturen|plaatsen|bevestigen)\b"#,
        "删除|发送|发布|提交|确认|削除|送信|投稿|確認|삭제|보내기|전송|게시|확인|हटाएं|भेजें|удалить|отправить|опубликовать|подтвердить|حذف|إرسال|نشر|تأكيد",
    ]
    private static func has(_ any: [String], _ label: String) -> Bool { any.contains { VoiceCommand.matches($0, label) } }

    /// Never pressed by voice at all: it costs money.
    public static func costs(_ label: String) -> Bool { has(costly, String(label.prefix(400))) }
    /// Pressed only after you have said yes: a word misheard here costs money or loses something.
    public static func risky(_ label: String) -> Bool { costs(label) || has(lossy, String(label.prefix(400))) }
    /// Menu items that lose something.
    public static func loses(_ title: String) -> Bool { risky(title) || VoiceCommand.matches(#"\b(trash|bin|empty|force quit|reset|discard|revert|clear|close all|quit|uninstall|eject|papierkorb|corbeille|papelera|cestino)\b"#, title) }

    public enum Care: Sendable { case free, ask, never }
    /// The one rule for everything that gets pressed, however it was asked for.
    public static func care(_ x: PageItem) -> Care {
        // A video, or a headline to read: "How to buy a house" buys nothing. A short link may well be a button.
        if x.video != nil || x.kind == .link && (x.heading || words(x.label).count > 8) { return .free }
        // Changing how many: "Remove one adult".
        if x.kind == .button, VoiceCommand.matches(#"^(remove|add|decrease|increase) (one |an? )?(adult|child|infant|room|guest|traveller|traveler|passenger|pet)s?\b"#, x.label) { return .free }
        if costs(x.label) { return .never }
        // Buttons that lose something, or speak for you.
        let button = x.kind == .button || x.kind == .link, speaks = #"^(order|reply( all)?|accept|join|decline|leave|call)$|\b(reply all|accept (invitation|invite|request|offer|call)|leave (the |this )?(group|channel|team|server|chat|conversation|organi[sz]ation|meeting|call))\b"#
        return risky(x.label) || button && !x.opens && (loses(x.label) || VoiceCommand.matches(speaks, x.label)) ? .ask : .free
    }

    /// A field that is never filled in by voice, nor read: passwords, codes, cards and accounts. `label` with all that is written around it.
    public static func secret(_ label: String) -> Bool {
        VoiceCommand.matches(#"\b(pass ?(word|code|phrase|key)|pin( code)?|cvv2?|cvc2?|csc|(card|account|routing|sort|iban|swift) ?(number|no|code|holder)|name on (the )?card|cardholder|card (expiry|expiration)|expir(y|ation)( date)?|mm ?/ ?yy(yy)?|valid (thru|until)|security (code|answer|question)|one[- ]time (code|password)|verification code|2fa|otp|(recovery|seed|secret) (phrase|key|code|words)|private key|api key|(access|auth) token|iban|bic|ssn|social security|national insurance|passport (number|no)|aadhaar|tax id)\b"#, label)
            || VoiceCommand.matches(#"\b(passwort|kennwort|mot de passe|contraseña|clave|senha|wachtwoord|kartennummer|prüfnummer|numéro de carte|número de (la )?tarjeta|numero (della )?carta|número do cartão|kaartnummer|geheimzahl)\b|密码|パスワード|暗証番号|비밀번호|пароль|كلمة المرور|पासवर्ड"#, label)
    }

    /// Where a Return sends what was typed.
    public static func sends(app: String, field: String) -> Bool {
        ["com.tinyspeck.slackmacgap", "com.apple.MobileSMS", "net.whatsapp.WhatsApp", "ru.keepcoder.Telegram", "org.telegram.desktop", "com.hnc.Discord", "com.microsoft.teams2", "com.microsoft.teams", "org.whispersystems.signal-desktop", "com.facebook.archon", "us.zoom.xos", "com.google.Chat"].contains(app)
            || VoiceCommand.matches(#"\b(message|reply|comment|chat|direct message)\b"#, field) && !VoiceCommand.matches(#"\bsearch\b"#, field)
    }

    /// Where a Return runs what was typed, and there is no way back.
    public static func runsCommands(app: String, field: String) -> Bool {
        ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty", "org.alacritty", "io.alacritty", "net.kovidgoyal.kitty", "co.zeit.hyper", "com.github.wez.wezterm", "org.tabby", "com.apple.ScriptEditor2"].contains(app)
            || VoiceCommand.matches(#"\b(terminal|console|shell|command prompt)\b"#, field)
    }
}

extension VoiceCommand {
    /// While it stays open and nobody has spoken to it for a while, talk in the room or a video must not do harm. Only these
    /// count then without its name: each is small, needs nothing online, and is undone by saying the opposite.
    public var isHarmless: Bool {
        switch action {
        case .scrollDown, .scrollUp, .scrollTop, .scrollBottom, .louder, .quieter, .mute, .playPause, .nextDesktop, .previousDesktop, .minimise, .restore: return true
        default: return false
        }
    }
}

extension Int {
    /// Digits from a page can be any length.
    init(sane x: Double) { self = x.isFinite ? Int(Swift.min(Swift.max(x, -1e15), 1e15)) : 0 }
}
