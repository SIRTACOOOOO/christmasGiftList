# Setup guide

You need a free [Supabase](https://supabase.com) account, a GitHub repository with GitHub Pages turned on, Node.js (for the CLI and tests), and about 30 minutes. Use a **separate development project** first.

## 1. Create the Supabase project

1. In Supabase, click **New project**. Pick a name, a region near your users and a strong database password. Save the password in a password manager.
2. Open **Project Settings → API Keys** and note the **Project URL** and the **publishable key** (starts with `sb_publishable_`). If your project only shows the older "anon" key, use that.

## 2. Build the database

In **SQL Editor → New query**, paste each file below **in this order** and click **Run**. Each must finish without errors.

1. `supabase/migrations/20261103000001_schema.sql`
2. `supabase/migrations/20261103000002_security.sql`
3. `supabase/migrations/20261103000003_rpc.sql`
4. `supabase/migrations/20261104000004_username_auth.sql`
5. `supabase/migrations/20261105000005_first_names.sql`
6. `supabase/migrations/20261106000006_profiles_priorities_avatars.sql`
7. `supabase/migrations/20261107000007_budget_and_secret_santa.sql`
8. `supabase/migrations/20261108000008_chat_blacklist_previews.sql`
9. `supabase/migrations/20261109000009_santa_auto_order_ticks.sql` (run this one after 8; it replaces the High / Medium / Low priority with a movable order)
10. `supabase/migrations/20261110000010_push_reply_people.sql` (phone notifications, replying to a chat message, full names inside a group, and prices in link previews)
11. `supabase/migrations/20261111000011_push_faster.sql` (run after 10; makes notifications faster and adds the Settings > Notifications check)
12. `supabase/migrations/20261112000012_push_profile_picture.sql` (run after 11; the sender's profile picture shows in notifications)
13. `supabase/migrations/20261113000013_push_letter_avatar.sql` (run after 12; people without a picture get their coloured letter circle in notifications)
14. `supabase/migrations/20261114000014_this_or_that.sql` (run after 13; "this or that" and "this and that" gifts)
15. `supabase/migrations/20261115000015_more_parts.sql` (run after 14; up to six gifts in one "and" / "or" gift)
16. `supabase/migrations/20261116000016_read_only_links.sql` (run after 15; read-only links for people without an account)
17. `supabase/migrations/20261117000017_link_ticking.sql` (run after 16; links hide bought gifts, and can optionally let people tick gifts off)

(Or with the Supabase CLI: `npx supabase link --project-ref YOUR-REF` then `npx supabase db push`.)

These files have not yet been run on a real project. If one fails, copy the error and fix it before continuing. Then run `supabase/tests/rls_check.sql` and confirm: every table has `rls_enabled = true`, the `anon` queries return no rows, and `authenticated` can read only `id`, `username` and `created_at` on `profiles`.

## 3. Deploy the Edge Function

The function lets people sign in with a username instead of an email. It holds the only privileged key, inside Supabase.

Run these from the project folder (the one that contains the `supabase` folder). `npx` runs the Supabase CLI without installing it globally. Node.js is required.

```
npx supabase login
npx supabase link --project-ref YOUR-REF
npx supabase functions deploy account --no-verify-jwt
npx supabase functions deploy preview --no-verify-jwt
npx supabase functions deploy push --no-verify-jwt
npx supabase secrets set ALLOWED_ORIGINS=https://yourname.github.io,http://localhost:8000
```

If the deploy asks for Docker, add `--use-api` to the deploy command.

**Without the command line:** in the dashboard open **Edge Functions → Deploy a new function → Via Editor**. Name it exactly `account`, paste in the whole of `supabase/functions/account/index.ts`, and deploy. Then open the function's settings and turn **off** "Verify JWT". Add the secrets under **Edge Functions → Secrets**.

Check it worked: `curl -i -X OPTIONS "https://YOUR-REF.supabase.co/functions/v1/account" -H "Origin: http://localhost:8000" -H "Access-Control-Request-Method: POST"` should answer `204` (a `404 NOT_FOUND` means the function isn't deployed under that name).

### What is the sign-up code?

The sign-up code is a short shared password that **you** choose, to keep strangers from creating accounts on your site. It works like a door code for a private party:

- **You set it once:** `npx supabase secrets set SIGNUP_CODE=SnowyPines24`.
- **You share it with the people you invite** (in the same message as the site link). They type it in the "Sign-up code" box when creating their account.
- **If you never set one,** anyone with the link can sign up, and the box doesn't appear on the sign-up form at all. When you do set one, the box appears and the code is required.
- It is only checked when an account is **created**. It does not affect logging in later, and it is not the same as a group's invite code (which controls who can join a group and see its lists).
- To change it, set a new value. Existing accounts keep working. To switch it off, run `npx supabase secrets unset SIGNUP_CODE`.

Optional secrets (set with `npx supabase secrets set NAME=value`):

| Secret | Purpose |
|---|---|
| `SIGNUP_CODE` | If set, new accounts must enter this code. Good for private family sites. Leave unset for open sign-up |
| `SIGNUP_LIMIT_PER_HOUR` | New accounts allowed per network address per hour (default 5) |
| `EMAIL_DOMAIN` | Domain for the placeholder login addresses (default `users.giftlist.invalid`). Nothing is ever emailed. If Supabase rejects the default, use a domain you own |

`ALLOWED_ORIGINS` takes website origins only (scheme and host, no path).

## 4. Configure sign-in (Authentication)

| Where in the dashboard | Setting |
|---|---|
| **Sign In / Providers → User Signups** | Turn **off** "Allow new users to sign up". Accounts are created only through the Edge Function, so nobody can bypass its sign-up code and limits. The Email provider itself must stay enabled |
| **Sign In / Providers → Anonymous sign-ins** | Off |
| **Password requirements** | Minimum length 8 |
| **URL Configuration → Site URL** | Your live address, e.g. `https://sirtacooooo.github.io/christmasGiftList/` |
| **Redirect URLs** | Not used by sign-in. You may add your site and `http://localhost:8000/**` anyway |

You do **not** need to set up email sending: no emails are sent.

## 5. Connect the website

Fill in `config.js`:

```js
window.GIFT_CONFIG = {
  SUPABASE_URL: 'https://YOUR-PROJECT-REF.supabase.co',
  SUPABASE_KEY: 'sb_publishable_...'
};
```

### What is public and what is secret

| Value | Where it may live |
|---|---|
| Project URL | Public. In `config.js` |
| Publishable (or anon) key | Public. In `config.js`. Security comes from the database rules, not from hiding this key |
| `service_role` / secret key (`sb_secret_…`) | **Secret.** Never in the website or git. Supabase gives it to the Edge Function automatically. You only use it yourself for `scripts/admin-reset-password.mjs`, in your own terminal |
| Database password, `SIGNUP_CODE` | **Secret.** Never in git |

The website refuses to start if `config.js` contains a secret key. GitHub Pages serves static files and Actions variables don't reach them, so the public values go straight in `config.js`.

## 6. Try it locally

```
python3 -m http.server 8000
```

Open `http://localhost:8000`, create an account (full name, password, recovery question), create a group, add a gift, then try Export and Import in the Account area.

## 7. Run the tests (development project only)

```
npm install
DEV_PROJECT_CONFIRM=yes SUPABASE_URL=https://YOUR-REF.supabase.co SUPABASE_PUBLISHABLE_KEY=sb_publishable_... npm test
```

If you set `SIGNUP_CODE`, also set it in your shell. The tests create several throwaway users through the real sign-up, check permissions and surprise-gift privacy through the real API, test sign-in, recovery and deletion, then delete the users. They create about seven test accounts from one network address, so on a dev project set `npx supabase secrets set SIGNUP_LIMIT_PER_HOUR=50` first. They refuse to run without `DEV_PROJECT_CONFIRM=yes`. **Never run them against production.**

Also check by hand with two browsers: tick a gift in one and confirm the owner's browser never shows it. Add a surprise gift and confirm the owner can't see it.

## 8. Deploy to GitHub Pages

1. Commit and push the project to the branch Pages serves.
2. **Settings → Pages → Build and deployment:** *Deploy from a branch*, branch *main*, folder */ (root)*. There is no build step.
3. Open your site once it's deployed.

## 9. Bring over a list from the old Google Sheet

Each person can bring their own list across in a minute: in the old sheet, open their tab and choose **File → Download → Comma Separated Values (.csv)**. Then they sign up on the new site and use **Import from CSV** under their own list. The import understands the old sheet's columns (Gift names, Approx. price, Links, notes), skips filler rows and duplicates, and shows a preview before adding anything.

## 10. Secret Santa, budgets and QR invitations

- **Secret Santa:** menu, then Secret Santa. Anyone in a group can start one: choose a name, an optional **budget for each person you give to**, and the **most names** anyone can draw (1 to 5).
  - **Everyone in the group is in automatically.** Nobody has to join.
  - **Opt out:** anyone can leave a Secret Santa before the draw with **Opt out**, and come back with **Opt back in**.
  - **People I should not give to:** each person can tick the people they must not be given, for example their husband or wife. Only that person can see their own list, not even the organizer.
  - **Fewer names:** if the maximum is more than 1, anyone can choose to draw fewer. Their name then goes into the draw fewer times, so they give and get fewer gifts.
  - **Draw names:** the organizer (or the group owner) presses it. Everyone then sees only their own names, with the budget left for each person. Every gift you tick off on that person's list comes out of that budget, with a warning before you go over. It is separate from your personal budget.
  - **If the draw is refused:** a very small group with many "should not give to" choices or different name counts can make a fair draw impossible. The site says so and nothing is drawn. Change a choice and try again.
  - **Redo the draw** erases everything and reopens the Secret Santa.
- **Movable gift order:** on your own list, press **Arrange my list**, then drag gifts or use the up and down arrows. First is your top pick. Everyone else sees your list in that order by default, with numbers.
- **After Christmas:** menu, then After Christmas. **Clear all my ticks** removes the ticks you made on other people's lists. **Clear all ticks on my own list** gets your list ready for next year. Neither deletes a gift, so something that was ticked but never arrived is still on the list. Surprise gifts stay marked as bought.
- **Several accounts:** menu, then **Add another account**, then log in. Your accounts then appear under **Switch account**. **Log out** only removes the account you are using; **Log out of all accounts** removes every one on this device. Do not use this on a shared computer.
- **Personal budget:** menu, then Budget. Only you can see it. Use the **Budget** link on any gift on someone else's list to track it. It does not include your Secret Santa budget.
- **Group chat:** the **Chat** button at the top right opens a panel on the right (the menu is on the left). Each group has its own chat. Messages older than 30 days disappear: they are hidden immediately, removed whenever someone posts in that group, and (optional) removed every night if you switch on the `pg_cron` extension under Database, then Extensions, *before* running migration 8. People can send **anonymously** and **@mention** each other. Joining, leaving and Secret Santa events appear in the chat as notices.
- **Gift previews:** tap a gift's name. The `preview` function reads the page's public title, picture and description (it refuses private or internal addresses and caches results for 7 days). Shops that block automated visits show "no preview", and the Open the page button still works.
- **QR invitations:** in Groups, press **Show QR code** under a group. Scanning it opens `your-site/#join=CODE`, asks the person to log in or sign up, then asks them to confirm joining. The invite code box still works as before. **New invite code** invalidates old codes and old QR codes. QR codes are drawn by a library loaded from `cdn.jsdelivr.net`.
- **Appearance:** menu, then Appearance: same as device, light or dark. Midnight is always dark.

## 11. Change the app icon

`icons/maskable-512.png` is the **master icon**. Every other icon (the 192 px app icon, the iPhone icon, the browser tab icon and `favicon.ico`) is generated from it. To use your own: replace that file with a 512 x 512 PNG that fills the whole square with a solid background and keeps the artwork inside the middle 80%, then run:

```
pip install pillow
python3 scripts/make-icons.py
```

Then bump `CACHE` in `sw.js` (for example `giftlist-v4`) so installed copies pick up the new icon.

## 12. Install it on a phone

The site is an installable app (PWA). It must be opened over `https` (GitHub Pages is) or on `localhost`.

- **Android (Chrome):** open the menu (top left) and tap **Install app on this device**. Or use Chrome's own menu, then "Install app".
- **iPhone / iPad (Safari):** tap the Share button, then **Add to Home Screen**.
- **Desktop Chrome or Edge:** use the install icon in the address bar.

The installed app opens full screen, uses your chosen theme's color for the status bar, and reopens straight to your lists. It needs a connection to load lists. Only the page itself is kept for offline, never your gifts or account data.

After you change files on GitHub, installed copies update the next time they open with a connection. If a phone seems stuck on an old version, close the app and reopen it once. To force every device to refresh, change `CACHE = 'giftlist-v1'` in `sw.js` to `giftlist-v2`.

## Someone forgot their password and their answer

```
SUPABASE_URL=... SUPABASE_SERVICE_ROLE_KEY=... node scripts/admin-reset-password.mjs "Username" "TemporaryPassword1"
```

Tell them the temporary password privately and ask them to change it in Account.

## Troubleshooting

| Problem | Fix |
|---|---|
| "Add your Supabase URL and publishable key" | `config.js` is empty or not uploaded |
| "Could not reach the sign-in service" | The browser could not complete the request. See "Sign-in service not reachable" below |
| "Could not create the account" | Check the function logs in the dashboard. If it mentions an invalid email, set the `EMAIL_DOMAIN` secret |
| "That sign-up code is not right" | Match the `SIGNUP_CODE` secret exactly |
| "Too many attempts" | Rate limits. Wait 15 minutes (or an hour for sign-ups) |
| Stuck on "Syncing..." | Open the browser console (F12) and the Network tab and look for a request that stays pending or red. Also check the function's logs under Edge Functions. An old service worker on `localhost:8000` can interfere: Application > Service Workers > Unregister, or use another port |
| Lists are empty | Join or create a group. People only see lists of group-mates |
| An SQL file fails | Run files in order on a fresh project and send me the error message |
| Changed `config.js` but nothing changes | Hard refresh (Ctrl+Shift+R or Cmd+Shift+R) |

## Sign-in service not reachable

1. **Is the function deployed?** Open `https://YOUR-REF.supabase.co/functions/v1/account` in a browser tab. Seeing `{"error":"Not found"}` means it is deployed. Seeing `Requested function was not found` means it is not: run `npx supabase functions deploy account --no-verify-jwt`.
2. **Is `SUPABASE_URL` right?** In `config.js` it must look like `https://abcdefghijklmnop.supabase.co`, with no path and no trailing slash.
3. **Does `ALLOWED_ORIGINS` match your site?** Run `npx supabase secrets list`. It should contain your site's address, such as `https://sirtacooooo.github.io`. Then redeploy the function once. If you are testing locally, include `http://localhost:8000`. Leaving the secret unset allows any website.
4. **Look at the browser console** (F12, then Console and Network). A red message about CORS means step 3. A 401 "Invalid JWT" means the function was deployed without `--no-verify-jwt`.
5. **Try a private window** with extensions off, since some ad blockers block requests to `*.supabase.co`.

## 13. Phone notifications (optional)

Notifications tell people about new group chat messages, @mentions, replies, and when a Secret Santa is drawn. They never mention gifts, so surprise gifts stay secret. Skip this section and the bell icon simply stays hidden.

1. **Make a key pair** (once): `npx web-push generate-vapid-keys`. It prints a public key and a private key.
2. **Public key into `config.js`:** set `VAPID_PUBLIC_KEY: 'the public key'`, then upload `config.js` to GitHub.
3. **Private key into Supabase** (pick any long random text for `PUSH_SECRET`):
   ```
   npx supabase secrets set VAPID_PUBLIC_KEY=... VAPID_PRIVATE_KEY=... VAPID_SUBJECT=mailto:you@example.com PUSH_SECRET=some-long-random-text
   npx supabase functions deploy push --no-verify-jwt
   ```
4. **Switch on `pg_net`:** dashboard → **Database → Extensions** → search `pg_net` → enable.
5. **Tell the database where to send messages** (SQL Editor, once; use the same `PUSH_SECRET`):
   ```sql
   update private.push_settings
      set url = 'https://YOUR-REF.supabase.co/functions/v1/push', secret = 'some-long-random-text'
    where id;
   ```
6. **Turn it on, per device:** open the site, open the menu and press the **bell icon**. The phone asks for permission.
7. **Check it:** menu → **Settings → Notifications → Check and send a test notification**. It tests every step (browser, permission, database, function, keys, the phone's push service) and tells you which one is broken. Use a real address for `VAPID_SUBJECT` (a made-up one is rejected by Apple's push service).

Notes:

- **Android / computers:** works in the browser, and in the installed app.
- **iPhone / iPad:** iOS 16.4 or newer, and only from the Home Screen app (Share → Add to Home Screen, open it from there, press the bell).
- Logging out or switching account turns notifications off for that device, so the next person never sees someone else's messages. Press the bell again after logging in.
- Notifications show the sender as a round picture: their profile picture (the link from their Account page), or their coloured letter circle when they have none (the same colours as in the app). Anonymous messages get a grey "?" circle, and the Secret Santa draw gets the round gift. The phone cuts the photo into a circle only when the website holding it allows that (most image sites do: Imgur, Gravatar, GitHub, Google). If a site does not, the photo is shown as it is, and if it is slow to load the letter circle is used so the notification is never held back.
- The small icon in the phone's status bar is a white gift (`icons/notification-badge.png`); Android only uses its shape, which is why a coloured icon there turns into a white square.
- The installed app's icon also shows a number for unread chat messages where the phone allows it.
- Slow? Notifications are sent with high urgency, so a sleeping Android phone wakes up for them. Phones also delay messages when **battery saver** is on or the app is "optimised" or put to sleep: set the browser or app to **Unrestricted** battery use in the phone settings. If one test notification arrives quickly but chat messages do not, the database step is the slow one: re-run 0011 and check Edge Functions → push → Logs.
- Nothing arrives? Run the check above first, then look at **Edge Functions → push → Logs**.
- When you change the VAPID keys, upload `config.js` and turn the bell off and on again on each device.

## 14. Share a product page straight into the app (optional)

Once the site is installed as an app, **Gift List** appears in the phone's Share menu.

- **Android (Chrome):** in any shop page, tap Share → **Gift List**. The app opens with Add gift ready: the link is in, and it fills in the name and price when the shop allows it. Tap **Save gift**. If Gift List is not in the Share menu, remove the installed app and install it again once, so the phone picks up the new setting.
- **iPhone / iPad:** Safari does not support this. Use a Shortcut instead: open **Shortcuts** → **+** → in the settings (ⓘ) turn on **Show in Share Sheet** and accept **URLs** only → add **URL Encode** (input: Shortcut Input) → add **Open URLs** with `https://YOUR-SITE/?url=` followed by the encoded text. Name it "Add to Gift List".
- Shared gifts always go on **your own** list.

## 15. Amazon and a.co links

The gift preview and the "fill in from the link" button understand Amazon (every country) and its short links (`a.co`, `amzn.to`, `amzn.eu`, `amzn.com`). Redeploy the preview function: `npx supabase functions deploy preview --no-verify-jwt` (it now has a second file, `amazon.ts`; the CLI uploads it automatically).

- Amazon often shows a "robot check" page to servers instead of the product. When that happens the preview is built from the link itself: the product name from the address (Amazon addresses usually contain it) and the picture from the product number. You still get a name and a picture; the price is only available when Amazon lets the page through.
- Previews made from the link alone are remembered for 1 day instead of 7, so the full page is tried again soon.
- `npm run test:amazon` checks all of this without the internet (Node 22 or newer).

## 16. Changing the app icon without reinstalling

**Settings → App icon** lets people pick the Home Screen icon. The address of `manifest.webmanifest` never changes; the service worker (`sw.js`) answers it with the manifest of the chosen icon (`manifest-<theme>-<light|dark>.webmanifest`). Chrome re-reads an installed app's manifest from time to time and updates the icon on its own.

- **Android and computers (Chrome, Edge):** the icon changes by itself, usually within a day of opening the app, and the phone may ask for confirmation.
- **iPhone / iPad:** Apple does not let a web app change its icon. The page offers the steps (remove the app, add it again from Safari); the icon you picked is used when you add it.
- The choice is remembered on that device only. Nothing is stored in Supabase.
- Needs the site served over https (GitHub Pages is) so the service worker runs.

## 17. Gifts made of several gifts ("this and that", "this or that")

In **Add gift**, press **+ Add another gift**. A second gift block opens, and you can keep pressing it (up to six gifts). Once there are two or more, **How do these gifts go together?** appears:

- **All of them: this and that:** the gifts go together. The preview shows one Bought box per gift, each ticked on its own. In the list the checkbox shows half-done while only some are bought, and the price shown is the total.
- **Pick one: this or that:** either one is fine. Ticking one box ticks all of them, and unticking any unticks all. Only the gift that was really bought is saved, so Secret Santa budgets count the right price. If one person ticks one choice, nobody else can tick another.
- **Separate gifts:** each gift is simply saved as its own gift on the list (nothing special about them). Only offered when adding, not when editing.
- Each gift has its own link, name, price and notes, and its own "fill in the name and price from this link?" question. **Remove** takes one out.
- The checkbox in the list only opens the preview, where the boxes live, so nothing is ticked by accident.
- Run migration 14 first (two gifts in one) and migration 15 (three to six). Until then the app keeps working: without 14 only "separate gifts" is offered, and with only 14 an "and" or "or" gift can have two parts.
- CSV export and import have a **Type** column and a column group (name, price, link, notes) for each extra gift: Gift 2, Gift 3, and so on. Old files without them still import. The JSON backup carries the same information.

## 18. Read-only links, and exporting someone else's list

**Read-only links** (Settings → *Share my list*, or "Share a read-only link" under your name on your list):

- Make **one link per person** (name it, for example *Grandma*) and choose how long it works: 1, 7, 30 or 90 days, or no end date. Turn any link off whenever you like; it stops working at once.
- Whoever opens the link sees your list without signing in. **Gifts that are already bought are not shown**, so nobody buys the same thing twice. For a gift made of several parts, only the parts still to buy are shown, and an "or" gift disappears once any choice is bought. They never see who bought what, and never see surprise gifts other people added for you.
- **Let them tick gifts off** (a checkbox when you make the link, off by default):
  - *Off:* view only. They cannot tick, add or change anything.
  - *On:* they get a checkbox per gift (per part for multi-part gifts; ticking one choice of an "or" gift ticks them all). A ticked gift counts like anyone's: your group sees it as bought, it disappears for every other link holder, and you never see it. The person who ticked still sees it ticked, so they can undo it (until they refresh, then it is gone from their list too).
  - They can only undo their own ticks. A link can tick at most 30 gifts a minute and 300 in total.
- Links to shops open as normal. The link looks like `https://your-site/#view=...` followed by 64 random characters (about 244 bits, so it cannot be guessed). The part after `#` is never sent to any server, including when someone clicks a shop link. Anyone who has the link can forward it, so use a short time for people you don't know well.
- **The owner is protected from spoilers on purpose:** if you open your own link while signed in, you see every gift and cannot tick, so you learn nothing about what is bought. (Someone determined to peek could open the link in a private window and notice which gifts are missing; the link only protects you as far as you want it to.)
- Settings shows each link's visits and whether it can tick off.
- Needs migrations 16 and 17. Until then the Share section says so.

**Export someone else's list** (a group's people list → *Export list*, or *Export this list* under their name when you look at their list):

- Choose what happens to gifts that are already bought: **cross them off** (the name is struck through and a *Bought* column says Yes, or Partly for an "and" gift with some parts bought), **leave them out**, or **show them like the others**.
- This only works for other people's lists. On your own list nobody (including you) can see what has been bought, by design, so there is nothing to cross off.
- Importing a file made this way leaves the crossed-off (bought) gifts out and cleans the strike-through marks.
