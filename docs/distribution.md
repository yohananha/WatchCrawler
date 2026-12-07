# Distributing WatchCrawler: the hosted (store) version

Two ways to run WatchCrawler:

| | Self-hosted (`setup.sh`) | **Hosted (Connect IQ Store)** |
|---|---|---|
| Who pays the AI | The user, with their own key | The developer |
| Setup for the user | Key, Fly account, SDK, USB copy | Install from the store, done |
| Server | One per user | One for everyone (`HOSTED=true`) |
| Price | Free | Free 7-day trial, then **$7.99 once** for 3 years of AI narration |

This file is the reasoning behind the hosted numbers. The mechanics are in
[`server/README.md`](../server/README.md#hosted-mode) and [`watch/README.md`](../watch/README.md).

## Why not Garmin's own paid apps

Garmin's paid-app program (since 2024) costs **$100/year** plus **15%** of each sale, and only works in
a handful of countries. That is a lot before knowing anyone will buy. Garmin still allows third-party
payment for apps in the store, so instead:

- the app is **free in the store**;
- the server runs the **trial and the licence** (it needs to know every watch anyway);
- the unlock is sold through a merchant of record. **Polar** is the live checkout (organization
  WatchCrawler, slug `watchcrawler`): a one-time **$7.99** product named WatchCrawler, success URL
  `https://watchcrawler.fly.dev/unlock`. The hosted server runs with `PAYMENT_PROVIDER=polar`.
  **Lemon Squeezy** is no longer the checkout. Its webhook can still revoke a refund of an order
  sold there. PayPal Checkout stays wired as an alternative and is not the checkout in use: it makes
  *you* the seller (business account, tax, chargebacks).

## Business model

1. Install from the store. The first contact with the server starts a **7-day trial** of AI narration.
2. After the trial the app keeps working with its built-in lines, and once a day shows an
   *"Out of Mana: restore it at &lt;url&gt;, code K7P3QX"* message. The code is also on the watch's
   **MENU** screen.
3. On the phone, the user opens the unlock page, types the code, and is sent to the checkout with the
   code attached; pays **$7.99** (or redeems a 100% coupon on the page itself).
4. The watch is licensed for **3 years**, at most **6 AI-written achievements a day** (the rest of the
   daily cap uses built-in lines). After 3 years: built-in lines, and the message comes back.

Coupons (`coupon add FRIEND 100 --uses 1`) give friends/testers a free or discounted unlock.

## What a user costs

One achievement ≈ 1,200 input + 80 output tokens with Claude Haiku 4.5 ($1 / $5 per million):
**$0.0016 per call**, or about **$0.0013** with a trimmed prompt. Add 10% for retries.

AI cost per licensed user (Haiku, 6/day cap):

| Usage | Per year | 3 years |
|---|---|---|
| Light, 4 calls/day | $2.09 | $6.26 |
| At the cap, 6/day | $3.13 | **$9.40** (hard worst case) |
| Expected, after churn (~1.45 active years out of 3) | | **≈ $4.55** |

Trial users who never buy cost about **$0.06** each (7 days × 6 × $0.0013). At a 10% conversion rate
that adds ≈ $0.55 to each sale.

Fixed costs, about **$60/year** (≈ $180 over 3 years): one always-on Fly machine (shared CPU, 256 MB,
~$2-3/month), a 1 GB volume, a domain if you want one. No Garmin fee.

| Users | Fixed cost per user, 3 years |
|---|---|
| 100 | $1.80 |
| 500 | $0.36 |

## What a sale nets

The table is the 5% + $0.50 schedule. Polar's public Starter plan, which is what an organization
created on or after 27 May 2026 starts on, is that rate, plus 1.5% when the card was issued outside
the US. That extra 1.5% is not in the table. Lemon Squeezy charged the same 5% + $0.50. Fees are on
the total the customer pays, tax included, and are not returned on a refund. Which plan this
organization is actually on is on the Polar billing page; this file does not assume Early Member
(4% + 40¢, only for organizations created before that date).

5% + $0.50 (PayPal Checkout in brackets for comparison):

| Price | Net |
|---|---|
| $4.99 | $4.24 ($4.24) |
| $5.99 | $5.19 ($5.19) |
| $6.99 | $6.14 ($6.15) |
| **$7.99** | **$7.09** ($7.10) |

Payouts have a small fixed fee per payout (PayPal payout is free above a minimum; bank payouts a few
dollars), so let them accumulate rather than paying out every sale.

## Price evaluation

- Expected cost per paying user ≈ $4.55 (AI) + $0.55 (trials) + $0.40-1.80 (fixed) ≈ **$5.5-6.9**.
- **$7.99 nets $7.09** on the 5% + $0.50 schedule: covers the expected case from the first ~100 buyers.
  A card issued outside the US also pays Polar's extra 1.5%. Only a user who hits the cap every single
  day for 3 years ($9.40) costs more than they paid.
- $5.99 runs slightly at a loss until about 500 users.
- If a lower price matters more: **$5.99 with a cap of 4/day** (worst case $6.26, expected ≈ $3).
- Upfront risk is only the infrastructure (~$5/month). Set `HOSTED_MONTHLY_BUDGET_USD` and a spend
  limit in the Anthropic console so a surprise can't run away.

The live price is **$7.99**. The notes above are why. Once there is real usage, compare tokens per
call and calls per day with the estimates (`GET /admin/stats`). A paid purchase has not been run
end to end yet.

## Checklist to go live

The Connect IQ Store listing is live:
[WatchCrawler: Sarcastic RPG Achievements](https://apps.garmin.com/apps/28b21704-ff4a-4887-bc45-5621236cd2ae).
Store **1.1.0** went live on 30 Nov 2026. Store **1.2.0** (per-announcement switches, and the
achievement name in the notification title) was submitted on 1 Dec 2026 and works.

- [x] Polar is the live checkout. Organization WatchCrawler (slug `watchcrawler`), one-time $7.99
      product named "WatchCrawler", success URL `https://watchcrawler.fly.dev/unlock`. The hosted
      server `watchcrawler.fly.dev` is deployed with `PAYMENT_PROVIDER=polar` (PR #6). Webhook
      `https://watchcrawler.fly.dev/webhook/polar`, API version 2026-10. Do not put `reference_id`
      in the Checkout Link's saved metadata. The webhook secret stays a Fly secret, not in git.
- [ ] If an order was sold on Lemon Squeezy, keep that webhook (`order_created` and `order_refunded`)
      so a full refund still revokes. Polar has replaced it as the checkout.
- [ ] Discounts for friends: 100% = our coupons (`coupon add FRIEND 100 --uses 1`); a partial
      discount is a code in the Polar dashboard (buyers type it in the same coupon box). The Checkout
      Link has to allow discount codes.
- [x] Hosted server deployed at `watchcrawler.fly.dev` with `PAYMENT_PROVIDER=polar`.
- [ ] Daily backup of `/data/licenses.db` (a `fly ssh console -C "sqlite3 ..."` cron, or
      `fly volumes snapshots` which Fly takes daily by default).
- [x] `watch/tools/build_personal.sh --store` with the public URL and the shared key, uploaded to the
      Connect IQ Store. Keep `watch/keys/developer_key.der` safe: every update must be
      signed with the same key.
- [x] Store listing is live (icon, screenshots, "7-day free AI trial, $7.99 one-time unlock = 3 years of AI
      narration; works with built-in lines without it", privacy policy URL):
      https://apps.garmin.com/apps/28b21704-ff4a-4887-bc45-5621236cd2ae
- [x] Privacy policy is live at https://watchcrawler.fly.dev/privacy. Activity data goes to the
      developer's server, then Anthropic (not used for training; deleted after a limited retention
      period; the device id is not sent). The last 10 achievement texts are kept per watch.
      Deletion on request (`DELETE /admin/devices/{code}`).
- [ ] Refund: in the Polar dashboard (or Lemon Squeezy, for an order sold there). A full refund takes
      back that order's years automatically (`order.refunded` with status `refunded`, or Lemon
      Squeezy `order_refunded`). A partial refund keeps them. By hand: `POST /admin/license {code, revoke:true}`.
- [ ] A real end-to-end paid Polar purchase has not been tested yet.
- [ ] Income tax on the payouts.
