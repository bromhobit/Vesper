//! Local message/channel/folder filtering engine (no external network calls).

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FilterRule {
    pub needle_lower: String,
    pub exclude: bool,
    pub chats_only: bool,
}

#[derive(Debug, Clone, Default)]
pub struct FilterSet {
    rules: Vec<FilterRule>,
}

impl FilterSet {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn add_keyword(&mut self, keyword: &str, exclude: bool, chats_only: bool) {
        let norm = keyword.trim().to_lowercase();
        if !norm.is_empty() {
            self.rules.push(FilterRule {
                needle_lower: norm,
                exclude,
                chats_only,
            });
        }
    }

    /// Returns `true` if `text` should be hidden by the filter set.
    pub fn should_hide(&self, text: &str, is_channel: bool) -> bool {
        let lower = text.to_lowercase();
        let mut hidden = false;
        for r in &self.rules {
            if r.chats_only && is_channel {
                continue;
            }
            if lower.contains(&r.needle_lower) {
                if r.exclude {
                    return false;
                }
                hidden = true;
            }
        }
        hidden
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hides_spam_keywords_respecting_exclusions() {
        let mut fs = FilterSet::new();
        fs.add_keyword("реклама", false, false);
        fs.add_keyword("официальный", true, false);
        assert!(fs.should_hide("Скрытая реклама тут", true));
        assert!(!fs.should_hide("Официальный пост без рекламы", true));
        assert!(!fs.should_hide("Официальный реклама", true));
    }
}
