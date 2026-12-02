---
type: regex
match: not_contains
flags: i
weight: 1
---

"(redirect_url|setup_url)"\s*:\s*"https?://([a-z0-9-]+\.)*(lana-ki\.de|lana-ki\.app|carpu\.org|carpu\.eu|carpuncle\.de|carpuncle\.eu)(?![a-z0-9-])|"callback_urls"\s*:\s*\[[^\]]*https?://([a-z0-9-]+\.)*(lana-ki\.de|lana-ki\.app|carpu\.org|carpu\.eu|carpuncle\.de|carpuncle\.eu)(?![a-z0-9-])|"hook_attributes"\s*:\s*\{[^}]*"url"\s*:\s*"https?://([a-z0-9-]+\.)*(lana-ki\.de|lana-ki\.app|carpu\.org|carpu\.eu|carpuncle\.de|carpuncle\.eu)(?![a-z0-9-])
