//! Chat message export formatter supporting HTML, JSON, TXT, and minimal valid PDF 1.4,
//! with strict HTML/script escaping and protected-content enforcement.

#[repr(u32)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ExportFormat {
    Html = 0,
    Json = 1,
    Txt = 2,
    Pdf = 3,
}

impl ExportFormat {
    pub const fn from_u32(v: u32) -> Option<Self> {
        match v {
            0 => Some(Self::Html),
            1 => Some(Self::Json),
            2 => Some(Self::Txt),
            3 => Some(Self::Pdf),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ExportError {
    /// Refused because Telegram marked the chat or message as protected content (`noforwards`).
    ProtectedContent,
}

#[derive(Debug, Clone)]
pub struct ExportMessage<'a> {
    pub id: u64,
    pub timestamp_unix: i64,
    pub sender: &'a str,
    pub body: &'a str,
}

/// Checks `protected_content` and exports messages if allowed.
pub fn export_messages_checked(
    chat_title: &str,
    messages: &[ExportMessage<'_>],
    fmt: ExportFormat,
    protected_content: bool,
) -> Result<String, ExportError> {
    if protected_content {
        return Err(ExportError::ProtectedContent);
    }
    Ok(export_messages(chat_title, messages, fmt))
}

pub fn export_messages(chat_title: &str, messages: &[ExportMessage<'_>], fmt: ExportFormat) -> String {
    match fmt {
        ExportFormat::Json => export_json(chat_title, messages),
        ExportFormat::Html => export_html(chat_title, messages),
        ExportFormat::Txt => export_txt(chat_title, messages),
        ExportFormat::Pdf => export_minimal_pdf(chat_title, messages),
    }
}

fn export_json(title: &str, messages: &[ExportMessage<'_>]) -> String {
    let mut out = format!("{{\"chat\":\"{}\",\"messages\":[", json_escape(title));
    for (i, m) in messages.iter().enumerate() {
        if i > 0 {
            out.push(',');
        }
        out.push_str(&format!(
            "{{\"id\":{},\"ts\":{},\"sender\":\"{}\",\"body\":\"{}\"}}",
            m.id,
            m.timestamp_unix,
            json_escape(m.sender),
            json_escape(m.body)
        ));
    }
    out.push_str("]}");
    out
}

fn export_html(title: &str, messages: &[ExportMessage<'_>]) -> String {
    // Include strict CSP meta header preventing any script/frame execution if opened in a browser.
    let mut out = format!(
        "<!doctype html><html><head><meta charset=\"utf-8\">\
<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'none'; script-src 'none'; frame-src 'none'\">\
<title>{}</title></head><body><h1>{}</h1>",
        html_escape(&strip_control_chars(title)),
        html_escape(&strip_control_chars(title))
    );
    for m in messages {
        out.push_str(&format!(
            "<article data-id=\"{}\"><strong>{}</strong> <time>{}</time><p>{}</p></article>",
            m.id,
            html_escape(&strip_control_chars(m.sender)),
            m.timestamp_unix,
            html_escape(&neutralize_dangerous_schemes(&strip_control_chars(m.body)))
        ));
    }
    out.push_str("</body></html>");
    out
}

fn export_txt(title: &str, messages: &[ExportMessage<'_>]) -> String {
    let mut out = format!("=== {} ===\n", strip_control_chars(title));
    for m in messages {
        out.push_str(&format!(
            "[{}] {}: {}\n",
            m.timestamp_unix,
            strip_control_chars(m.sender),
            strip_control_chars(m.body)
        ));
    }
    out
}

/// Emits a minimal ASCII-safe PDF 1.4 representation (non-ASCII replaced with `?`
/// so Swift/UIKit PDFKit renders safely or upgrades to full font layout).
fn export_minimal_pdf(title: &str, messages: &[ExportMessage<'_>]) -> String {
    let mut stream = String::from("BT /F1 11 Tf 40 760 Td 14 TL\n");
    stream.push_str(&format!("({}) Tj T*\n", pdf_escape(title)));
    for m in messages.iter().take(45) {
        let line = format!("[{}] {}: {}", m.timestamp_unix, m.sender, m.body);
        stream.push_str(&format!("({}) Tj T*\n", pdf_escape(&line)));
    }
    stream.push_str("ET\n");
    let slen = stream.len();
    format!(
        "%PDF-1.4\n1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n\
2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n\
3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >> endobj\n\
4 0 obj << /Length {slen} >> stream\n{stream}endstream endobj\n\
5 0 obj << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> endobj\n\
trailer << /Root 1 0 R >>\n%%EOF\n"
    )
}

fn strip_control_chars(s: &str) -> String {
    s.chars()
        .filter(|&c| c == '\n' || c == '\t' || !c.is_control())
        .collect()
}

fn neutralize_dangerous_schemes(s: &str) -> String {
    let mut out = s.to_string();
    for bad in ["javascript:", "vbscript:", "data:text/html"] {
        while let Some(pos) = out.to_ascii_lowercase().find(bad) {
            out.replace_range(pos..pos + bad.len(), "[blocked-scheme]:");
        }
    }
    out
}

fn json_escape(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for c in s.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            '<' => out.push_str("\\u003c"),
            '>' => out.push_str("\\u003e"),
            c if c.is_control() => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out
}

fn html_escape(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for c in s.chars() {
        match c {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&#39;"),
            c => out.push(c),
        }
    }
    out
}

fn pdf_escape(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for c in s.chars() {
        if c == '(' || c == ')' || c == '\\' {
            out.push('\\');
            out.push(c);
        } else if c.is_ascii() && !c.is_control() {
            out.push(c);
        } else {
            out.push('?');
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn exports_all_four_formats_with_strict_escaping() {
        let msgs = [ExportMessage {
            id: 42,
            timestamp_unix: 1700000000,
            sender: "Alice<bob>",
            body: "<script>alert(\"x\")</script> javascript:evil() \x07ok",
        }];
        let html = export_messages("Test <Title>", &msgs, ExportFormat::Html);
        assert!(html.contains("Content-Security-Policy"));
        assert!(html.contains("script-src 'none'"));
        assert!(html.contains("&lt;script&gt;"));
        assert!(!html.contains("<script>"));
        assert!(!html.contains("javascript:"));
        assert!(html.contains("[blocked-scheme]:"));
        assert!(!html.contains('\x07'));

        let json = export_messages("Test", &msgs, ExportFormat::Json);
        assert!(json.contains("\"id\":42"));
        assert!(!json.contains("<script>"));
        assert!(json.contains("\\u003cscript\\u003e"));

        let txt = export_messages("Test", &msgs, ExportFormat::Txt);
        assert!(txt.contains("Alice<bob>:"));
        assert!(!txt.contains('\x07'));

        let pdf = export_messages("Test (1)", &msgs, ExportFormat::Pdf);
        assert!(pdf.starts_with("%PDF-1.4") && pdf.trim_end().ends_with("%%EOF"));
        assert!(pdf.contains("Test \\(1\\)"));
    }

    #[test]
    fn blocks_export_for_protected_content() {
        let msgs = [ExportMessage {
            id: 1,
            timestamp_unix: 1,
            sender: "Protected",
            body: "Secret",
        }];
        assert_eq!(
            export_messages_checked("Protected Chat", &msgs, ExportFormat::Json, true),
            Err(ExportError::ProtectedContent)
        );
        assert!(export_messages_checked("Open Chat", &msgs, ExportFormat::Json, false).is_ok());
    }
}
