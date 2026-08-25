# Changelog

All notable changes to the **Outlook AI Email Triage** workflow template.
Format loosely follows [Keep a Changelog](https://keepachangelog.com/). Dates are `YYYY-MM-DD`.

## [2026-08-25]

### Added
- Initial published release. Schedule-triggered Outlook triage: an AI Agent with mail and calendar tools classifies each unread message into one of seven categories, drafts replies for the categories that need one, files noise into folders, and posts a Slack alert only for the categories worth an interruption.
- Four chat model nodes on the canvas (OpenRouter, OpenAI, Anthropic, Ollama) with one wired to the Agent, so model cost and quality can be compared on real mail.
- `AI-SETUP-PROMPT.md` that interviews an LLM about your inbox and emits a category taxonomy plus the three synced edits (Agent system message, Switch rules, Parse Triage `alertCats`).

### Notes
- Genericized from a personal build before publishing: mailbox folder IDs, credentials, Slack webhook, booking link, and owner name are `YOUR_*` placeholders, and the original job-search categories were replaced with a general business set (`RECRUITING`, `VENDOR_NOISE`).
