# Outlook AI Email Triage

An AI agent reads your unread Outlook mail on a schedule, sorts every message into one of seven categories, drafts a reply for the ones that need one, files the noise into folders, and pings Slack only for the messages that actually want you. It drafts; it never sends.

## Flow

```
Schedule Trigger (every 45 min)
  → Get many messages   (unread, in the watched folders, via a Graph filter)
  → Normalize           (flatten Outlook shape, drop your own contact-form mail)
  → AI Agent            [chat model + Outlook mail & calendar tools]
  → Parse Triage        (parse the agent's JSON, build the Slack text)
  → Switch (on category)
      Junk       → Move to Junk
      Vendor     → Move Vendor Noise
      Recruiting → Move Recruiting  → Slack Notification → Mark Read
      Alert      → Slack Notification → Mark Read
      fallback   → Mark Read
```

## Categories

The taxonomy lives in one place, the AI Agent's system message. These seven are a starting point; swap them for your own vocabulary.

| Category | What it means | Agent drafts? | Slack alert? | Filed to |
|---|---|---|---|---|
| `URGENT` | Escalation, outage, legal, money, or due inside 24h | yes | yes | stays put |
| `RECRUITING` | A human recruiter or hiring contact writing personally | no | yes | Recruiting folder |
| `SCHEDULING` | Meeting or availability request | yes, after a calendar check | yes | stays put |
| `ACTIONABLE` | A real person needs a substantive reply | yes | yes | stays put |
| `VENDOR_NOISE` | Automated transactional mail: receipts, account notices, ticket updates, no-reply senders | no | no | Vendor Notices folder |
| `JUNK` | Marketing, newsletters, signup confirmations, promotions | no | no | Junk Email folder |
| `FYI` | Informational, no action, not worth an alert | no | no | stays put |

Three things have to agree when you change the list: the categories in the Agent's system message, the `rightValue` on each **Switch** rule, and `alertCats` in **Parse Triage**. A category the Switch does not match falls through to the `extra` output and is only marked read.

## Why it's built this way

- **Drafts, never sends.** The agent's only write path into your mail is Outlook's Drafts folder. Every reply waits for you to read it and hit send. The three move operations and the read flag are the only other mutations, and none of them touch message content.
- **Mark Read is the universal terminator.** Every branch ends there. The trigger filter is `isRead eq false`, so marking the message read is the single thing that stops a message from being re-triaged on the next poll. That matters most for the folders you both watch and move into: without this node the workflow would re-classify the same mail every 45 minutes, burning tokens and re-drafting replies. If you rewire a branch, keep it ending at Mark Read.
- **Classify once, act on the classification.** The agent returns one JSON object and does not decide the routing. A deterministic Code node parses it and a Switch does the filing, so a hallucinated extra field cannot move mail to the wrong folder. Bad JSON degrades to `FYI`, the do-nothing category.
- **The category decides the tool budget.** Junk, vendor noise, FYI, and recruiting call no tools at all, which is most of the volume on a normal inbox. Only the categories that need a reply pay for tool calls.
- **Filtering happens in the Graph query, not in n8n.** `Get many messages` passes a `parentFolderId ... and isRead eq false` filter to Microsoft, so the workflow only ever pulls the mail it intends to process instead of fetching everything and discarding it.
- **Calendar read before calendar write.** On a `SCHEDULING` email the agent checks existing events around the proposed time before drafting, and only creates or edits an event once a meeting is explicitly confirmed.

## Requirements

- n8n (self-hosted or Cloud)
- A Microsoft 365 / Outlook account, plus a **Microsoft Outlook OAuth2** credential in n8n with mail and calendar scopes
- A chat model credential for whichever model node you wire up: OpenRouter, OpenAI, Anthropic, or a local Ollama
- A Slack incoming webhook URL (or swap the HTTP Request node for the native Slack node, or any other notifier)

## Setup

1. Import `workflow.json`.
2. **Attach credentials** (none are bundled). Every Microsoft Outlook node, tool and main path both, takes the same OAuth2 credential. Attach a credential to one chat model node and delete or leave the other three.
3. **Pick your model.** Four chat model nodes ship on the canvas; only **OpenRouter Chat Model** is wired to the Agent. To try another, drag the `ai_languageModel` connection to it. Keep the model you settle on and delete the rest.
4. **Fill the placeholders** in the table below.
5. **Create the destination folders** in Outlook (`Recruiting`, `Vendor Notices`, or whatever you name them) before the first run.
6. **Test on one message.** Mark a single email unread in a watched folder, then run the workflow manually. Check that the category is right, that a draft appeared in Outlook Drafts if the category calls for one, that Slack fired only for an alert category, and that the message came back marked read.
7. Activate.

### Placeholders

| Placeholder | Node | What to set |
|---|---|---|
| `YOUR_NAME` | AI Agent (system message, 3 places) | Your name. Steers the triage prompt and is the exact draft sign-off. |
| `YOUR_BOOKING_URL` | AI Agent, Draft Email | Your scheduling link (Calendly, Cal.com, Bookings). Drafts to prospects and scheduling requests get it as an anchor. |
| `YOUR_INBOX_FOLDER_ID`<br>`YOUR_WATCHED_FOLDER_ID_2`<br>`YOUR_WATCHED_FOLDER_ID_3` | Get many messages → Filters → Custom | The Outlook folders to poll. Drop the extra clauses if you only watch one. |
| `YOUR_JUNK_FOLDER_ID` | Move to Junk | Destination folder. Pick it from the dropdown instead of typing the ID. |
| `YOUR_RECRUITING_FOLDER_ID` | Move Recruiting | Destination folder. |
| `YOUR_VENDOR_FOLDER_ID` | Move Vendor Noise | Destination folder. |
| `YOUR_SLACK_WEBHOOK_URL` | Slack Notification | Your Slack incoming webhook. |
| `noreply@yourdomain.com`<br>`[yourdomain.com]` | Normalize | Senders and subject prefixes to skip entirely, so the agent never drafts a reply to your own contact form. Empty both lists to filter nothing. |

The three move nodes use a folder dropdown, so you can select the folder in the UI and never see an ID. The **Get many messages** filter needs raw IDs. Quickest way to get them: add a temporary Microsoft Outlook node set to **Folder → Get Many**, execute it, and copy the `id` of each folder you want.

## Notes & extensions

- **Poll interval.** 45 minutes on the Schedule Trigger. Tighten it for a busier mailbox, but every poll costs one Graph call per watched folder plus one model call per unread message.
- **Watched and written folders overlap.** If a move destination is also in the watched list, only the read flag stops a loop. See the Mark Read note above.
- **Slack alerts only for four categories.** `alertCats` in Parse Triage decides. Everything else files silently. `RECRUITING` alerts but deliberately shows no draft preview, because the agent does not draft for it.
- **Body text is the preview, not the full message.** Normalize passes Outlook's `bodyPreview` to the agent, which is short and cheap and enough to classify on. If your drafts need the whole thread, switch to the full body field and expect the token cost to rise.
- **No error branch.** Only Mark Read is set to continue on error. For an unattended mailbox, wire an error workflow (Error Trigger plus a Slack post) so a failed run is loud rather than silent.
- **Model choice is the main quality dial.** The four model nodes are there so you can measure it on your own mail rather than trust a benchmark. A small local model is enough for junk and vendor noise; the judgement calls (`ACTIONABLE` vs `FYI`, human recruiter vs ATS robot) are where a stronger model earns its cost.
- **Swap Slack for anything.** The notifier is a plain HTTP Request node posting `{ "text": "..." }`. Point it at Teams, Discord, Telegram, or ntfy and adjust the body.
- **Gmail instead of Outlook** is a straight node swap on the trigger query, the three move nodes, and the draft tool. The agent, Parse Triage, and Switch are unchanged.

## What's in this folder

| File | Purpose |
|---|---|
| [`workflow.json`](workflow.json) | The n8n workflow. Import this. |
| [`AI-SETUP-PROMPT.md`](AI-SETUP-PROMPT.md) | Paste into an LLM to design your own category taxonomy and walk through deployment. |
| [`CHANGELOG.md`](CHANGELOG.md) | Notable changes to this template. |

## License

MIT
