//! Vesper security policy evaluator: 17 preliminary risk-indicator domains,
//! IDN/punycode/homograph/bidi/userinfo checks, 5-way link policy decisions,
//! secret redactor, and authorization-session diff monitor.
//!
//! NOTE: The 17 preliminary domains are sourced from local read-only incident
//! evidence (`evidence.txt`) and are NOT proven cause of the Telegram session
//! revocation. This crate never contacts any domain and performs NO custom crypto.

use std::collections::HashSet;
use vesper_core::Decision;

pub const MAX_URL_LEN: usize = 8192;
pub const MAX_REDIRECTS_DEFAULT: u32 = 3;

pub const FLAG_NONE: u32 = 0;
pub const FLAG_RISK_INDICATOR: u32 = 1 << 0;
pub const FLAG_IDN_PUNYCODE: u32 = 1 << 1;
pub const FLAG_HOMOGRAPH: u32 = 1 << 2;
pub const FLAG_BIDI_OVERRIDE: u32 = 1 << 3;
pub const FLAG_USERINFO: u32 = 1 << 4;
pub const FLAG_UNTRUSTED_SCHEME: u32 = 1 << 5;
pub const FLAG_CONTROL_CHARS: u32 = 1 << 6;
pub const FLAG_IP_LITERAL: u32 = 1 << 7;
pub const FLAG_NON_STANDARD_PORT: u32 = 1 << 8;
pub const FLAG_REDIRECT_LIMIT: u32 = 1 << 9;
pub const FLAG_AUTO_OPEN_BLOCKED: u32 = 1 << 10;
pub const FLAG_USER_DENYLIST: u32 = 1 << 11;
pub const FLAG_USER_ALLOWLIST: u32 = 1 << 12;

/// Exactly 17 preliminary risk-indicator domains (NOT proven incident attribution).
pub const PRELIMINARY_RISK_DOMAINS: [&str; 17] = [
    "iosusclient.icu",
    "hsdjf.top",
    "dgjhsfgh.top",
    "fenlonn.top",
    "selina6y.com",
    "browsing-verify.com",
    "maolon.top",
    "guilonn.top",
    "bbwwddx.com",
    "lovesloop.com",
    "vever3eds.com",
    "vrgrt4t33.com",
    "fgdghj.top",
    "golden-digger.art",
    "hgsfdf.top",
    "vej29d1vaccwiuehfbsbw.com",
    "881dfh.shop",
];

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LinkEvaluation {
    pub decision: Decision,
    pub flags: u32,
    pub normalized_domain: String,
    pub normalized_scheme: String,
    pub reason: &'static str,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct SessionDiffSummary {
    pub added_count: u32,
    pub removed_count: u32,
    pub suspicious_new_count: u32,
}

#[derive(Debug, Clone, Default)]
pub struct SecurityPolicy {
    allow_domains: HashSet<String>,
    deny_domains: HashSet<String>,
}

impl SecurityPolicy {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn add_allow_domain(&mut self, raw: &str) -> bool {
        if let Some(norm) = normalize_domain_simple(raw) {
            self.deny_domains.remove(&norm);
            self.allow_domains.insert(norm);
            true
        } else {
            false
        }
    }

    pub fn add_deny_domain(&mut self, raw: &str) -> bool {
        if let Some(norm) = normalize_domain_simple(raw) {
            self.allow_domains.remove(&norm);
            self.deny_domains.insert(norm);
            true
        } else {
            false
        }
    }

    pub fn clear_user_lists(&mut self) {
        self.allow_domains.clear();
        self.deny_domains.clear();
    }

    pub fn evaluate_link(
        &self,
        raw_url: &str,
        user_gesture: bool,
        no_webkit_mode: bool,
        firefox_d_available: bool,
        redirect_depth: u32,
    ) -> LinkEvaluation {
        let trimmed = raw_url.trim();
        if trimmed.is_empty() || trimmed.len() > MAX_URL_LEN {
            return LinkEvaluation {
                decision: Decision::Deny,
                flags: FLAG_UNTRUSTED_SCHEME,
                normalized_domain: String::new(),
                normalized_scheme: String::new(),
                reason: "Empty or oversized URL",
            };
        }

        let mut flags = FLAG_NONE;
        if has_bidi_override(trimmed) {
            flags |= FLAG_BIDI_OVERRIDE;
        }
        if trimmed.bytes().any(|b| b < 0x20 || b == 0x7f) {
            flags |= FLAG_CONTROL_CHARS;
        }
        if (flags & (FLAG_BIDI_OVERRIDE | FLAG_CONTROL_CHARS)) != 0 {
            return LinkEvaluation {
                decision: Decision::Deny,
                flags,
                normalized_domain: String::new(),
                normalized_scheme: String::new(),
                reason: "Control or bidi override characters in URL",
            };
        }

        let Some(colon) = trimmed.find(':') else {
            return LinkEvaluation {
                decision: Decision::Deny,
                flags: FLAG_UNTRUSTED_SCHEME,
                normalized_domain: String::new(),
                normalized_scheme: String::new(),
                reason: "Missing URL scheme",
            };
        };
        let scheme = trimmed[..colon].to_ascii_lowercase();
        let after = &trimmed[colon + 1..];

        match scheme.as_str() {
            "https" | "http" => {}
            _ => {
                return LinkEvaluation {
                    decision: Decision::Deny,
                    flags: flags | FLAG_UNTRUSTED_SCHEME,
                    normalized_domain: String::new(),
                    normalized_scheme: scheme,
                    reason: "Disallowed or untrusted URL scheme",
                };
            }
        }

        let Some(rest) = after.strip_prefix("//") else {
            return LinkEvaluation {
                decision: Decision::Deny,
                flags: flags | FLAG_UNTRUSTED_SCHEME,
                normalized_domain: String::new(),
                normalized_scheme: scheme,
                reason: "Malformed HTTP(S) authority",
            };
        };

        let auth_end = rest.find(['/', '?', '#']).unwrap_or(rest.len());
        let authority = &rest[..auth_end];
        if authority.contains('\\') || authority.is_empty() {
            return LinkEvaluation {
                decision: Decision::Deny,
                flags: flags | FLAG_UNTRUSTED_SCHEME,
                normalized_domain: String::new(),
                normalized_scheme: scheme,
                reason: "Malformed authority component",
            };
        }

        let hostport = if let Some(at) = authority.rfind('@') {
            flags |= FLAG_USERINFO;
            &authority[at + 1..]
        } else {
            authority
        };

        let (raw_host, port) = split_host_port(hostport);
        let domain = raw_host.trim_end_matches('.').to_ascii_lowercase();
        if domain.is_empty() {
            return LinkEvaluation {
                decision: Decision::Deny,
                flags: flags | FLAG_UNTRUSTED_SCHEME,
                normalized_domain: String::new(),
                normalized_scheme: scheme,
                reason: "Empty host in URL",
            };
        }

        if let Some(p) = port {
            if !((scheme == "https" && p == 443) || (scheme == "http" && p == 80)) {
                flags |= FLAG_NON_STANDARD_PORT;
            }
        }
        if is_ip_literal(&domain) {
            flags |= FLAG_IP_LITERAL;
        }
        if domain.split('.').any(|lbl| lbl.starts_with("xn--")) {
            flags |= FLAG_IDN_PUNYCODE;
        }
        if !domain.is_ascii() {
            flags |= FLAG_HOMOGRAPH;
        }

        // Preliminary risk indicators ALWAYS deny regardless of gesture or allowlist.
        if is_risk_indicator_domain(&domain) {
            return LinkEvaluation {
                decision: Decision::Deny,
                flags: flags | FLAG_RISK_INDICATOR,
                normalized_domain: domain,
                normalized_scheme: scheme,
                reason: "Matched preliminary risk-indicator domain",
            };
        }

        if matches_domain_set(&domain, &self.deny_domains) {
            return LinkEvaluation {
                decision: Decision::Deny,
                flags: flags | FLAG_USER_DENYLIST,
                normalized_domain: domain,
                normalized_scheme: scheme,
                reason: "Blocked by local user denylist",
            };
        }

        if (flags & FLAG_USERINFO) != 0 {
            return LinkEvaluation {
                decision: Decision::Deny,
                flags,
                normalized_domain: domain,
                normalized_scheme: scheme,
                reason: "Userinfo spoofing pattern blocked",
            };
        }

        if redirect_depth > MAX_REDIRECTS_DEFAULT {
            return LinkEvaluation {
                decision: Decision::Deny,
                flags: flags | FLAG_REDIRECT_LIMIT,
                normalized_domain: domain,
                normalized_scheme: scheme,
                reason: "Redirect chain limit exceeded",
            };
        }

        if !user_gesture {
            return LinkEvaluation {
                decision: Decision::Deny,
                flags: flags | FLAG_AUTO_OPEN_BLOCKED,
                normalized_domain: domain,
                normalized_scheme: scheme,
                reason: "Automatic non-gesture navigation blocked",
            };
        }

        if matches_domain_set(&domain, &self.allow_domains) {
            let decision = if no_webkit_mode {
                if firefox_d_available {
                    Decision::OpenExternal
                } else {
                    Decision::CopyOnly
                }
            } else {
                Decision::Allow
            };
            return LinkEvaluation {
                decision,
                flags: flags | FLAG_USER_ALLOWLIST,
                normalized_domain: domain,
                normalized_scheme: scheme,
                reason: if no_webkit_mode {
                    "Allowlisted; routed without WebKit"
                } else {
                    "Allowed by local user allowlist"
                },
            };
        }

        if (flags & (FLAG_IDN_PUNYCODE | FLAG_HOMOGRAPH | FLAG_IP_LITERAL | FLAG_NON_STANDARD_PORT)) != 0 {
            return LinkEvaluation {
                decision: Decision::RequireConfirmation,
                flags,
                normalized_domain: domain,
                normalized_scheme: scheme,
                reason: "Suspicious host characteristics require confirmation",
            };
        }

        if no_webkit_mode {
            return if firefox_d_available {
                LinkEvaluation {
                    decision: Decision::RequireConfirmation,
                    flags,
                    normalized_domain: domain,
                    normalized_scheme: scheme,
                    reason: "NO-WEBKIT mode: confirm handoff to FirefoxD",
                }
            } else {
                LinkEvaluation {
                    decision: Decision::CopyOnly,
                    flags,
                    normalized_domain: domain,
                    normalized_scheme: scheme,
                    reason: "NO-WEBKIT mode: FirefoxD unavailable (Copy Link only)",
                }
            };
        }

        LinkEvaluation {
            decision: Decision::RequireConfirmation,
            flags,
            normalized_domain: domain,
            normalized_scheme: scheme,
            reason: "External link requires user confirmation",
        }
    }
}

pub fn is_risk_indicator_domain(raw: &str) -> bool {
    let Some(norm) = normalize_domain_simple(raw) else {
        return false;
    };
    let mut cur = norm.as_str();
    loop {
        if PRELIMINARY_RISK_DOMAINS.iter().any(|&d| d == cur) {
            return true;
        }
        match cur.find('.') {
            Some(dot) => cur = &cur[dot + 1..],
            None => return false,
        }
    }
}

fn matches_domain_set(domain: &str, set: &HashSet<String>) -> bool {
    if set.is_empty() {
        return false;
    }
    let mut cur = domain;
    loop {
        if set.contains(cur) {
            return true;
        }
        match cur.find('.') {
            Some(dot) => cur = &cur[dot + 1..],
            None => return false,
        }
    }
}

fn normalize_domain_simple(raw: &str) -> Option<String> {
    let clean = raw.trim().trim_end_matches('.').to_ascii_lowercase();
    if clean.is_empty() || clean.len() > 255 || clean.bytes().any(|b| b <= 0x20 || b == 0x7f) {
        return None;
    }
    Some(clean)
}

fn has_bidi_override(s: &str) -> bool {
    s.chars().any(|c| {
        matches!(
            c,
            '\u{202A}'..='\u{202E}' | '\u{2066}'..='\u{2069}' | '\u{200E}' | '\u{200F}' | '\u{061C}'
        )
    })
}

fn split_host_port(hostport: &str) -> (&str, Option<u16>) {
    if let Some(rest) = hostport.strip_prefix('[') {
        if let Some(close) = rest.find(']') {
            let host = &hostport[..=close + 1];
            let after = &rest[close + 1..];
            let port = after.strip_prefix(':').and_then(|p| p.parse::<u16>().ok());
            return (host, port);
        }
    }
    if let Some(colon) = hostport.rfind(':') {
        let p = &hostport[colon + 1..];
        if p.bytes().all(|b| b.is_ascii_digit()) {
            return (&hostport[..colon], p.parse::<u16>().ok());
        }
    }
    (hostport, None)
}

fn is_ip_literal(host: &str) -> bool {
    if host.starts_with('[') && host.ends_with(']') {
        return true;
    }
    let parts: Vec<&str> = host.split('.').collect();
    parts.len() == 4 && parts.iter().all(|p| !p.is_empty() && p.parse::<u8>().is_ok())
}

/// Redacts common secret patterns (query values, Bearer tokens, JWTs, API hashes, auth keys).
pub fn redact_secrets(input: &str) -> (String, u64) {
    let mut redactions = 0u64;
    let mut out = String::with_capacity(input.len());

    for (idx, word) in input.split_whitespace().enumerate() {
        if idx > 0 {
            out.push(' ');
        }
        let lower = word.to_ascii_lowercase();
        if lower.starts_with("bearer")
            || lower.contains("token=")
            || lower.contains("api_hash=")
            || lower.contains("password=")
            || lower.contains("auth_key=")
            || lower.contains("secret=")
            || (word.starts_with("eyJ") && word.matches('.').count() == 2)
            || (word.len() >= 32 && word.bytes().all(|b| b.is_ascii_hexdigit()))
        {
            out.push_str("[REDACTED]");
            redactions += 1;
        } else if let Some(qpos) = word.find('?') {
            out.push_str(&word[..=qpos]);
            out.push_str("[REDACTED]");
            redactions += 1;
        } else {
            out.push_str(word);
        }
    }
    (out, redactions)
}

/// Diffs two sets of hashed authorization/session IDs (never touches raw tokens).
pub fn diff_sessions(prev_hashes: &[u64], curr_hashes: &[u64]) -> SessionDiffSummary {
    let prev: HashSet<u64> = prev_hashes.iter().copied().collect();
    let curr: HashSet<u64> = curr_hashes.iter().copied().collect();
    let added = curr.difference(&prev).count() as u32;
    let removed = prev.difference(&curr).count() as u32;
    // Flag any newly appeared session when prior snapshot existed.
    let suspicious_new = if !prev.is_empty() { added } else { 0 };
    SessionDiffSummary {
        added_count: added,
        removed_count: removed,
        suspicious_new_count: suspicious_new,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn blocks_all_17_risk_indicators_and_subdomains() {
        assert_eq!(PRELIMINARY_RISK_DOMAINS.len(), 17);
        let pol = SecurityPolicy::new();
        for dom in PRELIMINARY_RISK_DOMAINS {
            let url = format!("https://sub.{dom}/path");
            let r = pol.evaluate_link(&url, true, false, true, 0);
            assert_eq!(r.decision, Decision::Deny, "{dom}");
            assert_ne!(r.flags & FLAG_RISK_INDICATOR, 0);
        }
    }

    #[test]
    fn enforces_no_webkit_copy_fallback_and_gesture_check() {
        let mut pol = SecurityPolicy::new();
        assert_eq!(
            pol.evaluate_link("https://example.org", false, true, true, 0).decision,
            Decision::Deny
        );
        assert_eq!(
            pol.evaluate_link("https://example.org", true, true, false, 0).decision,
            Decision::CopyOnly
        );
        pol.add_allow_domain("example.org");
        assert_eq!(
            pol.evaluate_link("https://example.org", true, true, true, 0).decision,
            Decision::OpenExternal
        );
    }

    #[test]
    fn blocks_bidi_userinfo_schemes_and_redacts_secrets() {
        let pol = SecurityPolicy::new();
        assert_eq!(
            pol.evaluate_link("javascript:alert(1)", true, false, true, 0).decision,
            Decision::Deny
        );
        assert_eq!(
            pol.evaluate_link("https://bank.example\u{202E}moc.live/", true, false, true, 0).decision,
            Decision::Deny
        );
        assert_eq!(
            pol.evaluate_link("https://user:pass@example.org/", true, false, true, 0).decision,
            Decision::Deny
        );
        let (clean, n) = redact_secrets("ok api_hash=012345 https://x.example/a?tok=secret");
        assert!(n >= 2);
        assert!(!clean.contains("012345"));
        assert!(!clean.contains("secret"));
    }

    #[test]
    fn session_diff_detects_new_and_removed_sessions() {
        let d = diff_sessions(&[1, 2], &[2, 3, 4]);
        assert_eq!(d.added_count, 2);
        assert_eq!(d.removed_count, 1);
        assert_eq!(d.suspicious_new_count, 2);
    }
}
