# Mi Mundo: product and UX review

Review of the app at `75d039c` (main, after PR #26), against `docs/REQUIREMENTS.md` v0.5.
Done by driving the real app in the iOS Simulator, with the code read only to confirm what was seen.

- **iPad mini (A17 Pro)**, portrait, light mode, default text size. Every flow: first run, parent home, queue, rewards, the kid's explore map, a full quiz, the flag drawing pad, the shop and flag review.
- **iPad Pro 13"**, portrait and landscape, dark mode, text size AX3 (accessibility extra-extra-extra-large): kid home, the country card and the quiz.
- Data: a real first run (parent Dad, kid Mia, a 6-country North Africa quiz, a 30-point reward), plus the `-uiTestSeed -uiTestRewards` debug data (Pat, Kit, a one-country France quiz).

**Not checked:** the drawing pad in landscape; the 10-minute lock when the app is in the background; Forgot PIN with device authentication; read-aloud audio quality; a grown-up playing a quiz; a full VoiceOver pass (I read only the accessibility tree); filters when there are several kids.
The host was under very heavy load during the review, so taps were slow. **Nothing here is about speed.**

Each finding gives:

- **Severity:** *must* (blocks or confuses the kid or parent, or breaks a requirement), *should* (a real improvement), or *could* (polish).
- **Effort:** S (hours), M (a day or two) or L (more).
- **Layer:** *presentation* (Swift only) or *rule* (the change belongs in the Rust core, per "Rust decides. Swift shows").

Three sessions are working in parallel on thin-stripe flag grading, moving the PIN lockout into Rust, and map VoiceOver. Findings that touch those areas point to them rather than repeat them.

---

## Top 10

| # | Finding | Sev | Effort | Layer |
|---|---|---|---|---|
| 1 | [C1](#c1-in-portrait-the-world-map-uses-a-third-of-the-screen) In portrait the map fills only about a third of the screen; countries are tiny. | must | M | presentation |
| 2 | [E1](#e1-in-portrait-the-drawing-canvas-is-small-and-half-the-screen-is-empty) In portrait the drawing canvas is small, with about 700 pt of empty space below it. | must | M | presentation |
| 3 | [D2](#d2-two-different-points-numbers-with-the-same-icon) Two different "points" numbers (this quiz and the balance) share one star icon, which is also the star rating. | must | S | presentation |
| 4 | [D3](#d3-the-results-map-is-hard-to-read) The results map is hard to read: "?" means "had a miss", amber looks like the yellow "being asked" fill, and green looks like green countries. | must | M | presentation |
| 5 | [D10](#d10-the-end-screen-undersells-part-credit-and-leads-nowhere) The end screen says "1 of 3 right" after a "So close" mirror flag, and offers no way to see what was missed. | must | M | rule + presentation |
| 6 | [A1](#a1-a-wrong-or-mismatched-pin-only-shakes) / [A2](#a2-during-lockout-cancel-is-disabled-too) A wrong PIN only shakes, and during lockout even Cancel is disabled, so a kid who wandered in is stuck. | must | S | presentation |
| 7 | [A3](#a3-there-is-no-way-to-add-a-second-parent) There's no way to add a second parent (§2). | must | M | presentation |
| 8 | [D5](#d5-wrong-answers-are-sometimes-too-easy-to-rule-out) Wrong answers can be ruled out at a glance (Morocco vs. Monaco and France; Libya vs. Malta). | should | M | **rule** |
| 9 | [D4](#d4-a-right-answer-gets-less-feedback-than-a-wrong-one) A right answer gets a small "Yes! +10"; there's no celebration, and the card jumps. | should | S | presentation |
| 10 | [D11](#d11-fractions-on-the-kids-home-screen) Kids see "¾ points" and "Half points", which is hard reading for ages 6–8. | should | S | presentation |

---

## Findings by area

### A. First run, PIN and profiles

#### A1. A wrong or mismatched PIN only shakes
- **Where:** First run → "Make a PIN" → enter a different PIN on "Type it again". Also: parent button → enter a wrong PIN.
- **Problem:** The pad shakes and clears. No text says what went wrong, and VoiceOver announces nothing. A parent setting up can't tell "mismatch" from "typo". A kid at the parent gate learns nothing either (which is fine), but the parent doesn't learn they mistyped.
- **Recommendation:** Under the dots, show "Those didn't match. Try again." on confirm, and "That's not the PIN." on login. Post an accessibility announcement. Keep the shake. After the second wrong try, add a tries-left hint ("2 more tries before a short wait").
- Severity **must** · Effort **S** · Layer **presentation**. The count of tries comes from the lockout rule; see the PIN-lockout session.

#### A2. During lockout, Cancel is disabled too
- **Where:** Parent button → wrong PIN 5 times → "Too many tries. Try again in 29 s."
- **Problem:** `PinPadView` puts `.disabled(locked)` on the whole grid, Cancel included. Whoever triggered the lockout (most likely a kid) can't leave the sheet, so the kid's own app is blocked for 30 s to 10 min.
- **Recommendation:** Disable only the digit keys. Keep Cancel live, and show the countdown as a live label.
- Severity **must** · Effort **S** · Layer **presentation**. Hand this to the PIN-lockout session, since it's touching the same view.

#### A3. There is no way to add a second parent
- **Where:** Parent home. There's no "Parents" section.
- **Problem:** §2 says any parent can add another from parent mode. The only parent is the one made at first run. The planned kid vs. grown-ups feature (§3.8, "Dad 38 · Mom 45") needs more than one grown-up.
- **Recommendation:** Add a "Grown-ups" section above "Kids" in parent home, with "Add a grown-up" (name, avatar, PIN). Put each grown-up's own row there too (see A4).
- Severity **must** · Effort **M** · Layer **presentation** (accounts are stored in Swift).

#### A4. A parent can't change their own PIN or profile
- **Where:** Parent home.
- **Problem:** The only way to change a PIN is Forgot PIN. A parent who suspects a kid saw them type it has no plain "Change PIN".
- **Recommendation:** Tapping your own row in "Grown-ups" opens Edit (name, avatar) and "Change PIN" (old PIN, then new PIN twice).
- Severity **should** · Effort **M** · Layer **presentation**.

#### A5. Kid rows: the chevron promises a detail page; archive is hidden
- **Where:** Parent home → Kids → tap a kid. Swipe left on a kid.
- **Problem:** The chevron suggests "see more about Mia", but it opens an edit sheet. §5.2 stats have nowhere to live yet. Archive is a swipe action with no confirmation, so it's both hard to find and easy to trigger by mistake.
- **Recommendation:** Make the row open a kid page: progress (§5.2), recent quizzes, drawings to review, then Edit and Archive at the bottom. Put Archive behind a confirm ("Archive Mia? Their scores are kept. You can bring them back.").
- Severity **should** · Effort **M** (page), **S** (confirm) · Layer **presentation**. The stats on the page would come from Rust.

#### A6. "Who's playing?" is mostly empty, and the gauge isn't explained
- **Where:** Kid home → people button.
- **Problem:** The cards are clear, but the bottom 60% of the screen is blank. A new kid's attendance gauge is five empty bars, with no word for what it is.
- **Recommendation:** Centre the cards vertically and make them larger. Under the gauge, add a readable line such as "3 days this week", with a read-aloud button.
- Severity **could** · Effort **S** · Layer **presentation**.

#### A7. Avatar labels and choice
- **Where:** Add a kid → avatar grid.
- **Problem:** VoiceOver reads "Avatar 🦊" (the emoji's name, if it's read at all). There are 12 choices, which is few for a household with several kids.
- **Recommendation:** Give each avatar a label ("Fox"), and consider about 24 choices.
- Severity **could** · Effort **S** · Layer **presentation**.

### B. Parent home, queue, rewards and review

#### B1. "No quiz today" is a dead end
- **Where:** Parent home with an empty queue.
- **Problem:** "No quiz today. Add one to the queue." is plain text. The parent has to find the + elsewhere.
- **Recommendation:** Make the empty state a button that opens the quiz editor.
- Severity **should** · Effort **S** · Layer **presentation**.

#### B2. Things waiting for a parent are easy to miss
- **Where:** Parent home → Rewards row. Parent home → Flag drawings row.
- **Problem:** A reward waiting to be given shows as a grey `.badge(1)`. Drawings the app marked and the parent hasn't looked at have no badge at all. These are the two things a parent opens the app to do.
- **Recommendation:** Add a "Waiting for you" section at the top of parent home: "Mia bought Ice cream · Give". "2 new flag drawings · Look". Use a red badge on the rows.
- Severity **should** · Effort **S** · Layer **presentation**. A "seen" flag on drawings would be stored data, not a rule.

#### B3. Important actions are hidden behind gestures
- **Where:** Queue: "swipe right on another quiz to make it today's". Kids: swipe to archive.
- **Problem:** Swipe actions are invisible, and help text describing a gesture is a sign the gesture is the wrong control.
- **Recommendation:** Keep the swipes, and also put "Make today's quiz" and "Archive" in the row's context menu and on the detail screen.
- Severity **should** · Effort **S** · Layer **presentation**.

#### B4. Quiz editor: good, with small gaps
- **Where:** Parent home → Queue → +.
- **Problem:**
  - On the mini the editor is a small form sheet with a lot of scrolling.
  - The region list doesn't show which countries a region holds until you pick it.
  - The random picker has no "Use these" button; you go Back to accept.
- **Recommendation:**
  - Use `.presentationSizing(.page)` or a larger detent on the mini.
  - Show a country count under each region ("North Africa · 6").
  - Add a "Use these" button to the random picker.
- Severity **could** · Effort **M** · Layer **presentation**.

#### B5. Reward editor: the number pad covers Add
- **Where:** Rewards → + → tap the points field (iPad mini).
- **Problem:** The iPad's number-pad popover sits over the Add button, so you have to dismiss it first.
- **Recommendation:** Use a stepper with preset chips (10, 25, 50, 100, 250) beside the field, or put Add in the navigation bar.
- Severity **could** · Effort **S** · Layer **presentation**.

#### B6. Rewards: Undo is next to Given, and undoes without asking
- **Where:** Rewards → a bought reward → Given / Undo.
- **Problem:** The two buttons sit side by side. Undo refunds the kid at once, with no confirm. A slip either gives a refund nobody wanted or marks a treat given that wasn't. Nothing records which grown-up gave it.
- **Recommendation:** Put Undo in a confirm ("Give Mia back 30 points?"). Record and show "Given by Dad · today".
- Severity **should** · Effort **S** · Layer **presentation**. The refund itself is already a Rust rule.

#### B7. Flag review: awkward wording, and no visible effect on points
- **Where:** Parent home → Flag drawings → a drawing.
- **Problem:** The verdict choices read "Right (the app)" and "Not right (you)". When you override, nothing says how the kid's points change. The kid isn't told either, so their balance silently moves.
- **Recommendation:**
  - Use the label "The app said: right". Make the buttons "It's right" and "It's not right".
  - Show "Mia gets +11" or "Mia loses 11" before confirming.
  - Show the kid a one-time note on their next visit: "Dad looked at your flag of France: +11!".
- Severity **should** · Effort **S** · Layer **rule + presentation**. The point change for a verdict should come from Rust, and `FlagDrawing.setVerdict` is already on the list to move.

#### B8. No progress or stats for parents yet (§5.2)
- **Where:** Parent home.
- **Problem:** Not built yet. There's nowhere to see how a kid is doing, which is what keeps a parent setting quizzes.
- **Recommendation:** Build it as the kid page in A5. See the §3.6 guidance below; the parent view can use the same Rust board data in more detail.
- Severity **should** · Effort **L** · Layer **rule** (Rust stats) **+ presentation**.

### C. Explore map

#### C1. In portrait, the world map uses a third of the screen
![Kid home in portrait on the iPad mini: the world map sits in a band across the middle, with large empty navy areas above and below.](ux-review/01-portrait-map.png)
- **Where:** Kid home, any iPad in portrait, at world zoom. The same happens on the 13".
- **Problem:** The map is sized to fit the width, so in portrait it fills about 30% of the height. The rest is empty navy. Countries in Europe, Central America and the Caribbean are a few points across, too small for a kid's finger. Landscape is fine.
- **Recommendation:** In portrait, open at a zoom that fills the height (cropping the Pacific, or centred on the kid's last region). Let the kid pan sideways. Keep the globe button as "show the whole world". In quizzes, keep fitting to the quiz's region, which already works well.
- Severity **must** · Effort **M** · Layer **presentation**. The geometry that frames the view is in Rust; if the framing rule lives there, this is a small rule change.

#### C2. Zoom buttons zoom around the screen centre, not the selected country
- **Where:** Explore → tap Brazil → tap + twice.
- **Problem:** Brazil leaves the screen while its card stays open. A kid who taps + wants to see *that* country bigger.
- **Recommendation:** When a country is selected, zoom around it.
- Severity **should** · Effort **S** · Layer **presentation**.

#### C3. The country card covers half the map in portrait, and Close is small
- **Where:** Explore → tap a country (portrait).
- **Problem:** The card is placed away from the country, which is good, but in portrait it still covers the bottom-right half of the map. Close is 40×40 pt, under the 44 pt minimum. A larger target suits young kids anyway.
- **Recommendation:** In portrait, use a bottom card about 40% tall, with the map framed above it. Make Close 44 pt or more, and let a tap on empty sea close the card.
- Severity **should** · Effort **S** · Layer **presentation**.

#### C4. VoiceOver runs the landmark names together
- **Where:** Country card → "Famous places" (accessibility tree).
- **Problem:** It reads "Christ the RedeemerIguazu FallsAmazon Rainforest".
- **Recommendation:** Make each place its own element, or join them with ", ". Hand this to the map-VoiceOver session. Related: tapping a floating map control by its label fails, because the full-screen "World map" element sits on top of it. That session should check that the zoom buttons and the card can be reached.
- Severity **should** · Effort **S** · Layer **presentation**.

#### C5. The selected country is tinted red
- **Where:** Explore → tap a country.
- **Problem:** Elsewhere in the app, red means "wrong" (quiz answers, flag results). A red selection can read as "you got that wrong".
- **Recommendation:** Use the quiz's "being asked" yellow, or a thick outline, for selection. Keep red only for "wrong".
- Severity **could** · Effort **S** · Layer **presentation**.

#### C6. Large type: the people icons overlap their label
- **Where:** iPad Pro, AX3 text → Explore → a country card.
- **Problem:** The card wraps well, but the population icons draw over "People".
- **Recommendation:** Stack the label above the icons at accessibility sizes.
- Severity **could** · Effort **S** · Layer **presentation**.

### D. Quiz

#### D1. The quiz doesn't tell the kid what to do
- **Where:** Kid home → Today's quiz.
- **Problem:** The map frames the region and outlines the targets in blue, but nothing says "Tap a country with a blue line". A 6-year-old may wait for a question that never comes.
- **Recommendation:** On a first visit, show a one-line prompt with read-aloud ("Tap a country with a blue line to start"). Show it again if the kid is idle for about 8 s.
- Severity **should** · Effort **S** · Layer **presentation**.

#### D2. Two different "points" numbers with the same icon
- **Where:** In a quiz, the header shows ★ 21 (this quiz). On kid home, the top bar shows 🛍 53 points (balance). On the end screen, "+21 points" uses a star in a circle. The star rating also uses ★.
- **Problem:** A kid sees "21" in the quiz and "53 points" at home, and can't tell which is real or why they differ. The same star means "points this quiz" and "how well you did".
- **Recommendation:** Keep one icon for points everywhere: a coin, or the shopping bag the shop already uses. Keep ★ for star ratings only. Label the quiz header "+21 this quiz".
- Severity **must** · Effort **S** · Layer **presentation**.

#### D3. The results map is hard to read
![The France flag result: France shows a brown "?" badge after a mirror-image drawing, and the two flags have no labels.](ux-review/04-mirror-result.png)
- **Where:** During and after a quiz, finished countries are coloured and badged.
- **Problem:**
  - "?" means "you missed one here", but kids read "?" as "still to do" or "unknown".
  - The amber "had a miss" fill is close to the yellow "being asked" highlight, and to the map's own peach and orange fills.
  - Green "all right" is close to the map's green countries.
  - It is not colour-blind safe: red/green and amber/yellow pairs.
- **Recommendation:**
  - Use badges that say the result: ✓ for all right, a small number for "2 of 3", or ½ for a partial.
  - Put results on a neutral map: grey out non-quiz countries while a quiz runs.
  - Pick a result palette that doesn't clash with the base map, and check it with a colour-blindness simulator.
  - Add a small legend in the quiz header.
- Severity **must** · Effort **M** · Layer **presentation** (Rust already decides each country's state).

#### D4. A right answer gets less feedback than a wrong one
- **Where:** Any question → pick the right answer → Check my answer.
- **Problem:** A wrong answer gets a sentence, colours and the country picked shown on the map, which is good. A right answer gets a small "Yes! +10". Then the card's layout jumps as buttons change. For a 6–8-year-old, the right answer is the moment to reward.
- **Recommendation:** Add a short celebration: the points flying to the header, a sound, a haptic, and a varied cheer read aloud ("Yes! That's Egypt!"). Keep the card's height fixed between states.
- Severity **should** · Effort **S** · Layer **presentation**.

#### D5. Wrong answers are sometimes too easy to rule out
- **Where:** North Africa quiz. Morocco was offered with Monaco and France; Libya with Italy, Malta and Montenegro.
- **Problem:** A kid can drop answers across the sea, or tiny European states, without knowing any geography, so the question tests less than it seems to.
- **Recommendation:** In `quiz_choices`, draw wrong answers mainly from land neighbours and the same sub-region (for Morocco: Algeria, Tunisia, Mauritania, Western Sahara). Use far-off countries only to fill. Keep one "easy" wrong answer for young kids if you want, by design.
- Severity **should** · Effort **M** · Layer **rule** (Rust `quiz_choices`).

#### D6. No progress within a country
- **Where:** A country with name, capital and flag questions.
- **Problem:** Nothing shows "question 2 of 3", so the kid doesn't know how long a country takes.
- **Recommendation:** Show three small dots on the card for the questions on this country.
- Severity **could** · Effort **S** · Layer **presentation**.

#### D7. The card jumps sides and covers targets
- **Where:** In a quiz, move from a western country to an eastern one.
- **Problem:** The card flips left or right to avoid the country, so the answer buttons move every time. Sometimes it covers countries still to do.
- **Recommendation:** In portrait, dock the card at the bottom and frame the map above it. In landscape, keep the card on one side and frame the map in the rest.
- Severity **should** · Effort **M** · Layer **presentation**.

#### D8. After the quiz, the map resets to the whole world
- **Where:** Finish a quiz → Done.
- **Problem:** The results map, the most useful thing the kid has made, disappears.
- **Recommendation:** Stay on the quiz's region with results showing for a moment, or show the results map on the end screen (see D10).
- Severity **should** · Effort **S** · Layer **presentation**.

#### D9. Coming back to a quiz doesn't pick up where you were
- **Where:** In a quiz, stop part-way through a country → Keep going.
- **Problem:** The country in progress isn't selected again. "Find one for me" does pick it.
- **Recommendation:** Select the unfinished country when resuming.
- Severity **could** · Effort **S** · Layer **presentation**.

#### D10. The end screen undersells part credit and leads nowhere
![The end screen: one star of three, "Nice work! You're learning.", "1 of 3 right", "+21 points" and "First try: full points." above a Done button.](ux-review/05-quiz-summary.png)
- **Where:** France quiz: name right, capital wrong, flag drawn as a mirror image (¾ credit).
- **Problem:**
  - Just after "So close!", the kid reads "1 of 3 right", which feels harsh.
  - "First try: full points." is under +21, but the kid got part credit, so it reads like a contradiction.
  - There's no "See what I missed" and no way to try again.
- **Recommendation:**
  - Show the three parts: "1 right · 1 so close · 1 to learn" (the mirror counts as "so close").
  - Add "See my map" (the results, D8) and "Try the missed ones" (a retake at the next attempt's value).
  - Rephrase the worth line: "This was your first try, so you earned full points for it."
- Severity **must** · Effort **M** · Layer **rule + presentation**. Whether part credit counts towards stars and "right" is a scoring rule in Rust. See the requirements questions.

#### D11. Fractions on the kid's home screen
- **Where:** Kid home → top bar: "Play again · ¾ points". Quiz end: "Half points".
- **Problem:** Ages 6–8 mostly can't read ¾. It's also a second number competing with the points (D2).
- **Recommendation:** For kids, show worth as pictures, for example 4 coins, 3 coins, 2 coins, or "Max points: 30". Keep the fractions in the parent views.
- Severity **should** · Effort **S** · Layer **presentation** (`QuizWorth` is Swift text).

#### D12. Pick from four: VoiceOver says "Flag 1" to "Flag 4", and "+7" isn't explained
- **Where:** A flag question → the pick-from-four option.
- **Problem:** VoiceOver reads only "Flag 1..4", which is unusable without sight. That may be intended so the names aren't given away, but then it needs a description such as "red, white and blue stripes". After answering, "+7" appears with no "half points for picking" note. Once in pick mode, the kid can't go back to drawing.
- **Recommendation:**
  - Describe each flag's colours and layout in its label.
  - Say "+7 (half points for picking)".
  - Allow switching back before answering.
- Severity **should** · Effort **S** · Layer **presentation**. The descriptions could come from Rust flag data.

### E. Drawing pad

#### E1. In portrait, the drawing canvas is small and half the screen is empty
![The drawing pad in portrait on the iPad mini: a small white canvas top-left, tools on the right, and about half the screen empty below.](ux-review/02-draw-pad-portrait.png)
- **Where:** A flag question → Draw (iPad mini, portrait).
- **Problem:** The canvas is about 567×425 pt, with about 700 pt of blank space under it. Small canvases make wobbly lines and missed fills for small hands.
- **Recommendation:** In portrait, put the canvas full-width at the top (flag ratio), with the tools in one or two rows below.
- Severity **must** · Effort **M** · Layer **presentation**.

#### E2. Fill is a toggle, and there's no Draw tool
- **Where:** Drawing pad → Fill.
- **Problem:** "Fill" switches into a mode. To draw again you tap Fill again. No button says "Draw", so a kid stuck in Fill doesn't know how to get out.
- **Recommendation:** Use two tools side by side: ✏️ Draw and 🪣 Fill, one always selected.
- Severity **should** · Effort **S** · Layer **presentation**.

#### E3. The colours have no names
- **Where:** Drawing pad → paint box.
- **Problem:** VoiceOver and colour-blind kids can't tell the dark red from the red, or the two blues, apart.
- **Recommendation:** Give each colour an accessibility label ("Dark red"). Show the name under the colour that's selected.
- Severity **should** · Effort **S** · Layer **presentation**.

#### E4. Back is small text, and leaving is unclear
- **Where:** Drawing pad → top-left "Back".
- **Problem:** It's a small text link in a screen otherwise made of big buttons, and it's not clear what happens to the drawing.
- **Recommendation:** Use a 44 pt button. If something has been drawn, ask "Leave your drawing?".
- Severity **could** · Effort **S** · Layer **presentation**.

#### E5. The dashed outline is hard to see, and Libya's is wrong
- **Where:** Drawing pad → Add outline, on a dark fill. The flag of Libya.
- **Problem:** Thin dashed lines vanish on black and dark blue. Libya's outline shows three equal stripes, but the real flag's middle band is twice as tall.
- **Recommendation:** Draw the outline as a dash with a light/dark halo. Fix the Libya outline data and check other flags with unequal bands (Colombia, Spain, Thailand). Hand those to the thin-stripe flag grading session.
- Severity **could** · Effort **S** · Layer **rule/data** for the proportions, **presentation** for the line.

#### E6. The "Show colours" confirm appears far from its button
- **Where:** Drawing pad → Show colours.
- **Problem:** The confirm popover is anchored at the bottom of the screen, far from the button that opened it.
- **Recommendation:** Anchor it to the button.
- Severity **could** · Effort **S** · Layer **presentation**.

#### E7. The flag result doesn't say which flag is which
- **Where:** After a drawing (see screenshot under D3).
- **Problem:** The two flags sit side by side with no "Yours" and "The real flag" labels. With a mirror image they look almost alike.
- **Recommendation:** Label them, and put the real flag on the right every time.
- Severity **should** · Effort **S** · Layer **presentation**.

### F. Shop

#### F1. "30 more to go" is tiny and faint
- **Where:** Kid home → points → a reward that costs more than the balance.
- **Problem:** The most motivating line in the shop is the least visible.
- **Recommendation:** Show a progress bar on the reward card, with "30 more to go!" in body size.
- Severity **should** · Effort **S** · Layer **presentation**.

#### F2. Buying: a small popover with no "Not now", and no "you'll have N left"
- **Where:** Shop → Buy.
- **Problem:** The confirm is a small popover. The only way out is tapping outside it, and the kid doesn't see what they'll have left.
- **Recommendation:** Use a sheet: the picture, "Buy Ice cream for 30? You'll have 32 left." and two big buttons, "Yes, buy it" and "Not now".
- Severity **should** · Effort **S** · Layer **presentation**. The balance after buying should come from Rust.

#### F3. Small details after buying
- **Where:** After buying.
- **Problem:** "Yay!" is a small button. The waiting list shows a date, not "Today".
- **Recommendation:** Make the button full-width. Use relative dates.
- Severity **could** · Effort **S** · Layer **presentation**.

### G. Dark mode, large type and the 13"

#### G1. In dark mode the zoom buttons lose their plates
![Kid home on the iPad Pro in dark mode at AX3 text: the zoom and globe buttons are white glyphs with no background plate.](ux-review/06-dark-large-type.png)
- **Where:** iPad Pro, dark mode → kid home or a quiz.
- **Problem:** The zoom and globe buttons turn into bare white glyphs. The map stays light, so over a pale country they nearly disappear.
- **Recommendation:** Keep a solid plate (white or `systemBackground`) behind the map controls in both modes.
- Severity **should** · Effort **S** · Layer **presentation**.

#### G2. In dark mode, the disabled "Pick an answer" is nearly invisible
- **Where:** iPad Pro, dark mode → a question, before choosing.
- **Problem:** Dark text on a dark button. The kid doesn't see that there's a step after choosing.
- **Recommendation:** Use a visible disabled style: an outline with secondary text.
- Severity **should** · Effort **S** · Layer **presentation**.

#### G3. On the 13", the quiz card is small for the space
- **Where:** iPad Pro → quiz.
- **Problem:** The card is sized for the mini, which leaves a lot of room unused on the larger screen.
- **Recommendation:** Scale the card and its buttons up on large screens.
- Severity **could** · Effort **S** · Layer **presentation**.

---

## What works well (keep these)

- **The wrong-answer moment.** "Good try! It's Morocco." Red ✗ on the pick, green ✓ on the answer, the picked country named on the map and then hidden again. It's kind, clear and it teaches. ![A wrong answer: Tunisia is marked red with ✗, Morocco green with ✓, and both are named on the map.](ux-review/03-wrong-answer.png)
- **"So close: it's a mirror image!"** The flag feedback names the mistake in kid language.
- **Finishing a country reveals its capital star, landmarks and ✓.** A real reward for finishing.
- **Stopping a quiz.** "Stop now? Your answers are saved. You can finish later." Then kid home offers "Keep going · North Africa".
- **The quiz editor.** Picking a region fills in the name. The editor shows the country summary, "Points for a perfect first try", help text that explains attempts, and a random picker ("Random: Southeast Asia").
- **First run flows on.** After making the parent, "Add a kid" opens by itself.
- **Read-aloud everywhere,** on questions and on each answer. Keep it on everything new (board, kid vs. grown-ups).
- **Population as people icons.** Numbers kids can see.
- **Map features appear on zoom,** with labels for rivers, lakes, the Sahara and mountains. Explore has no country names, as the requirements ask.
- **Landscape on the 13".** The map fills the screen and the card sits in a corner. This is the model for C1 and D7.
- **Points add up.** 62 = 10+15+10+10+7+10, and 30 was spent cleanly, leaving the right balance.
- **Parents can override a flag verdict,** with the real flag beside the drawing and a "Go back to the app's verdict" escape.
- **"Emblems and small details are just for fun: they're not marked."** It sets expectations before the kid starts drawing.
- **Large type mostly reflows,** on the country card and the quiz card.

---

## Requirements questions

1. **What does "right" mean for stars and the end screen when part credit was earned?** Today a ¾ mirror flag counts as not right in "1 of 3 right", but earns points. Does part credit count towards stars (§3.2's 90% / 60%), and how should the end screen say it? *(Rule.)*
2. **Should kids see fractions at all?** §3.3 and §3.4 talk in ¾ and ½. Is it OK to show kids coins or pictures and keep the fractions for parents?
3. **Can wrong answers cross a sea, or be micro-states?** §3.2 says "four buttons" but not how wrong answers are chosen. Proposal: neighbours and the same sub-region first. *(Rule.)*
4. **What does the "?" badge mean?** It's not in the requirements. Agree the result vocabulary (all right / some right / so close / none) and its icons before §3.6 reuses it.
5. **How does the day streak (§3.6) fit with the 5-of-7 cap (§3.7)?** The cap says rest days are fine; a plain streak punishes them. Should the streak count weeks with 5 days, or allow 2 rest days a week? *(Rule.)*
6. **Is the 5-day cap explained to kids?** If not, a kid who plays a 6th day sees nothing happen. Suggest a "You did your 5 days! Rest is fine." state.
7. **Where do adding a grown-up and changing a PIN live?** §2 says any parent can add another, but no screen is described. Proposal in A3 and A4.
8. **Do grown-ups have points, a balance or stats?** §3.8 needs grown-up scores. Do they also earn shop points (presumably not), and do they appear in §5.2?
9. **Should retakes earn points?** After the 4th try, a quiz is "Just for fun" (0 points). Is there a cooldown, or a way for a parent to reset the attempts for a new term?
10. **Should Explore offer a "show names" switch?** §3.1 says no labels, which suits quizzing, but a 6-year-old exploring can't find Peru without names. A parent-controlled "Show names in Explore" option would help.
11. **What's the parent's quiz entry point?** The parent home has a "Today's quiz" capsule. Is this how grown-ups play for §3.8, and do they play the same quiz as the kid on the same day?
12. **What happens when a parent overrides a verdict?** Is the kid told about the points change (B7)?
13. **Does a tie count as a kid win in §3.8?** The celebration rule needs to know. *(Rule.)*

---

## Guidance for the next two designs

### §3.6 Personal board

**Where it lives.** Tap the kid's avatar in the top bar. It's *their* page. Read-aloud on every tile. No other kid's data on it, so siblings aren't ranked against each other.

**Words and numbers.**
- Separate **points earned ever** ("My points: 1,240") from **points to spend** (shop balance). Use different words *and* icons; otherwise this becomes a third "points" number (D2). Suggest a trophy for lifetime points and the coin or bag for the balance.
- No fractions or percentages for kids. Use stars, counts and maps.

**Tiles, in order:**
1. **My points**: a big number, plus "+85 this week".
2. **Days**: the same gauge as the top bar, with words ("4 days this week"). If a streak is shown, make it forgiving (question 5), and never show a broken streak as "0" in red. Show "Best: 12 days" next to "Now: 3".
3. **My best countries**: a mini map of the kid's top 3 to 5 countries, filled in, with their flags. A map beats a list for this age.
4. **My continents**: continent shapes filled by mastery (pale → full), not bars.
5. **Getting better at**: "You got better at Africa!" with before → after stars. Rust should need a minimum number of attempts in both halves of the 30 days before naming anything, so one lucky quiz doesn't count. *(Rule.)*

**Empty and early states.** A new kid sees friendly placeholders ("Play a quiz to fill your map!"), not zeros.

**Data.** Every number on the board comes from one Rust call (for example a `board(kid, today)` record), including the "most improved" choice. Swift lays it out.

### §3.8 Kid vs. grown-ups

**When it shows.** On the quiz end screen, under the stars, only once the kid has finished. A small version can go on kid home as "This week: You 42 · Dad 38".

**Order and framing.**
- The **kid is always first**, whatever the scores. Grown-ups follow in a fixed order, not ranked.
- A grown-up who hasn't played this quiz shows "Dad: not played yet", never "0".
- When the kid wins (or ties: decide, question 13): a short celebration with read-aloud ("You beat Dad!"), and maybe a badge on the board.
- When the kid is behind: point forwards ("Mom is 3 ahead. Try the next one!"). No red, no "you lost".

**Numbers.** Compare first-attempt points on the same quiz, using the same coin or bag icon as everywhere else. Don't introduce a fourth number (avoid percentages for kids). If quizzes differ in size, Rust should say what's compared, and Swift shows that value without recalculating it.

**Grown-ups' scores.** They never go into the shop balance, and grown-ups don't need an end-screen celebration. A parent sees the same row in parent mode.

**Data.** Rust returns the rows and a `kidWins` (or ties) flag. Swift picks the celebration from that flag and doesn't compare the scores itself.

---

## Screenshots

All are cropped and resized from the simulator; mini unless noted.

| File | Shows |
|---|---|
| `ux-review/01-portrait-map.png` | C1: the portrait map uses a third of the screen |
| `ux-review/02-draw-pad-portrait.png` | E1: the small canvas and empty space in portrait |
| `ux-review/03-wrong-answer.png` | The wrong-answer feedback that works well |
| `ux-review/04-mirror-result.png` | D3 / E7: the "?" badge and the unlabelled flags |
| `ux-review/05-quiz-summary.png` | D10: "1 of 3 right" after part credit |
| `ux-review/06-dark-large-type.png` | G1: the iPad Pro in dark mode, AX3; bare zoom glyphs |
