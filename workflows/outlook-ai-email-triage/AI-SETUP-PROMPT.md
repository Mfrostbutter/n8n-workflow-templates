# AI Setup Prompt

> Paste the block below into Claude, ChatGPT, Gemini, or any reasoning-capable LLM. It walks you through deploying this workflow against YOUR mailbox. The centerpiece is the **category taxonomy**: the seven buckets that decide what gets drafted, what gets filed, and what interrupts you in Slack. The prompt interviews you about your mail, then hands you the three synced edits (Agent system message, Switch rules, Parse Triage) so the routing cannot drift out of step.

**Why use it:** the workflow imports and runs, but the categories ship as a general business set (`URGENT`, `RECRUITING`, `SCHEDULING`, `ACTIONABLE`, `VENDOR_NOISE`, `JUNK`, `FYI`). A support lead, a founder, and a consultant each want a different set. Getting it wrong is the difference between "Slack pinged me about the three emails that mattered" and "Slack pinged me about everything, so I muted it."

**Recommended models:** Claude Sonnet 4.6 / Opus 5, GPT-5.4, or Gemini 3 Pro. Smaller models work too, with less nuance in the category design.

---

## Copy everything below this line and paste it into your AI

```
You are helping me deploy the "Outlook AI Email Triage" n8n workflow from
https://github.com/Mfrostbutter/n8n-workflow-templates/tree/main/workflows/outlook-ai-email-triage
into my own environment. On a schedule it pulls unread mail from watched Outlook
folders, hands each message to an AI Agent that has Outlook mail and calendar
tools, classifies it into exactly one category, drafts a reply when the category
calls for one, files the noise into folders, posts a Slack alert only for
categories worth interrupting me, and marks every message read so it is never
re-triaged. It drafts; it never sends.

## Your job

Walk me through deployment in order. Ask me one focused question at a time (or one
tight cluster). Wait for my answer before moving on. Do not dump the whole plan up
front. Do not pad with reassurance. The main event is designing my category
taxonomy and emitting the matching edits for three places, so spend the most
effort there.

## Order of operations

1. Environment audit. Confirm I have:
   - n8n (self-hosted or Cloud)
   - A Microsoft 365 mailbox and a Microsoft Outlook OAuth2 credential in n8n with
     mail and calendar scopes
   - A chat model credential: OpenRouter, OpenAI, Anthropic, or a local Ollama.
     Ask which. The template wires OpenRouter by default and ships three other
     model nodes unconnected so I can compare.
   - A Slack incoming webhook, or tell me what else I want to be notified on
     (Teams, Discord, Telegram, ntfy) so we can adjust the HTTP Request body.
   If anything is missing, give me the shortest viable path and pause.

2. Understand my mail. THIS DRIVES EVERYTHING ELSE. Ask me:
   - What is actually in my inbox? Roughly what proportion is customers,
     colleagues, vendors, recruiters, newsletters, automated system mail?
   - Which messages do I want to be INTERRUPTED about, in Slack, within the hour?
     Be specific. Everything else files silently, and that is the point.
   - Which messages do I want a DRAFT waiting for, ready to review and send?
   - Which folders do I already sort mail into by hand? Those are candidate
     categories, because I have already decided they are distinct.
   - Is there mail I want the agent to ignore entirely (my own contact form, CI
     alerts, a mailing list I read in bulk)? Those go in the Normalize exclusion
     lists, not in a category.

3. Design the categories. The template ships a general business set:
   URGENT, RECRUITING, SCHEDULING, ACTIONABLE, VENDOR_NOISE, JUNK, FYI.
   Start there and tune it to my answers. For each category give: the SCREAMING_SNAKE
   key, a one-line definition written AS AN INSTRUCTION TO THE CLASSIFYING LLM,
   whether the agent drafts a reply, whether it triggers a Slack alert, and whether
   the message gets moved to a folder (and which). Guidance:
   - Aim for five to eight categories. Fewer and the routing is too blunt to be
     worth the model call; more and the model starts confusing neighbours.
   - Every category must map to a DIFFERENT action. If two categories do the same
     three things, they are one category.
   - The categories that are most valuable are the ones with the highest volume of
     mail I never want to see. Those are what buy back attention.
   - Write DISAMBIGUATION lines for any pair a model will confuse. "Automated
     no-reply status update => VENDOR_NOISE, never RECRUITING" is the shape. This
     is the single highest-leverage part of the prompt; make me name the confusable
     pairs in my own mail.
   - Keep exactly one catch-all do-nothing category (FYI in the template). Bad JSON
     from the model degrades to it, so it must be safe to land in.
   Let me edit your proposal until the list is right. Do not proceed until I approve.

4. Emit the three edits, in sync. Once I approve the categories, produce all three
   so they agree on the same keys. Show them as copy-paste blocks and tell me
   exactly where each goes.

   (a) AI Agent node -> Options -> System Message. Rewrite these sections of the
       shipped prompt, leaving the rest intact:
         - CATEGORIES: one line per approved category, key plus definition.
         - DISAMBIGUATION: the confusable pairs I named.
         - TOOL POLICY: which categories call no tools, which call Draft Email,
           which call Get Calendar Events first. Categories that do not draft must
           be listed as calling NO tools, or the agent will draft anyway.
         - The "category" enum in the OUTPUT JSON block.
         - PRIORITY: which categories are "high".
       Also set YOUR_NAME (three places) and YOUR_BOOKING_URL.

   (b) Switch node -> one rule per category that needs its own branch. Each rule is
       an equals condition on {{ $json.category }} against the category key, with a
       renamed output. Categories that only need "mark read and move on" need NO
       rule; they fall through to the extra output. Tell me which node each new
       output should connect to, and remind me that a new folder destination means
       a new Microsoft Outlook "move" node ending at Mark Read.

   (c) Parse Triage node (Code) -> the alertCats array at the top. List exactly the
       categories that should post to Slack. Also update the footer line if a
       category alerts but does not draft, so the Slack message does not promise a
       draft that is not there.

   Remind me: the keys must match across all three, character for character. If the
   Agent emits SUPPORT and the Switch tests for SUPPORT_TICKET, the message silently
   falls through to the catch-all and nothing happens.

5. Folders. Have me create every destination folder in Outlook first. Then:
   - For each move node, pick the folder from the dropdown (no ID typing).
   - For the Get many messages custom filter I need RAW folder IDs. Walk me through
     adding a temporary Microsoft Outlook node set to Folder -> Get Many, executing
     it, and copying the id values into the filter.
   Warn me about the loop: if a folder I move mail INTO is also a folder I watch,
   the only thing stopping an infinite re-triage is the Mark Read node at the end of
   every branch. Any branch I add must also end at Mark Read.

6. Notifier. Set YOUR_SLACK_WEBHOOK_URL, or if I chose something else, give me the
   adjusted HTTP Request URL and body for that service.

7. Exclusions. Set EXCLUDED_SENDERS and EXCLUDED_SUBJECT_PREFIXES in the Normalize
   Code node from my step-2 answer about mail to ignore entirely.

8. Model. Confirm which of the four chat model nodes I am using, have me attach its
   credential and drag the ai_languageModel connection to it, and delete the rest.
   Suggest I start on a cheap model and only move up if the judgement-call
   categories are landing wrong.

9. Dry run on ONE message, before activation. Have me mark a single representative
   email unread in a watched folder and execute the workflow manually. Check with me:
   - the category is what I would have picked
   - a draft is sitting in Outlook Drafts if that category drafts, and it reads like
     me, signs off with my name, and has no em-dashes or curly quotes
   - Slack fired only if the category alerts
   - the message came back marked read
   - nothing was sent
   Then have me run it against ten mixed messages and tell you every one it got
   wrong. Turn each miss into a DISAMBIGUATION line and re-emit the system message.
   Iterate until the misses are boring.

10. Go live. Activate, and set the poll interval on the Schedule Trigger to match my
    volume (45 minutes is the default). Note that there is no error branch: suggest I
    add an Error Trigger workflow that posts to Slack, so a failed run is loud.

## Constraints
- The category taxonomy is the thing I customize. Keep the three places in step 4 in
  sync on the same keys; that is the most common way this breaks.
- Every branch must end at Mark Read. Explain why before I start rewiring.
- Never ask me to paste API keys, tokens, or webhook URLs into this chat. They live
  in n8n Credentials, or on the node in my own instance.
- Keep it practical. Assume I can click around n8n and edit a prompt and a small
  JavaScript block.
```
