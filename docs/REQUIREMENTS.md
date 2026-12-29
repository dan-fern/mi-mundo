# Mi Mundo — Requirements

_Status: draft v0.5 · 2026-11-08_

A gamified geography app for a family: kids explore and get quizzed on a
world map, parents choose what to practise, set rewards and track progress.
Age-agnostic — fun for a young child, still useful for an adult.

## 1. Platform & constraints

| Item | Decision |
|---|---|
| First device | iPad mini 6 (iPadOS, Apple Pencil 2 + finger input) |
| UI | SwiftUI |
| Core logic | Rust, bridged to Swift with UniFFI (XCFramework) |
| Connectivity | Fully usable offline; refreshes map/fact data and syncs stats when online |
| Distribution | Sideload from Xcode for now; App Store possibly later |
| Source | Public, open source (MIT) on GitHub (`dan-fern/mi-mundo`) |
| Change tracking | Every PR adds a changelog fragment in `changes/`, collected into `CHANGELOG.md` |

## 2. Accounts

- **Parent** accounts (PIN-protected) and **child** accounts (one per kid).
- **Any number of parents.** Every parent is an equal admin with their own
  PIN; any parent can add another parent from parent mode. The last parent
  can't be archived or deleted.
- Local profiles on the device to start; cross-device sync (CloudKit) later.
- On launch the app asks **who's playing**. Picking a child goes straight to
  the explore worldview and logs attendance for that child (§3.7); picking a
  parent asks for the PIN and does not log attendance.
- **Parent mode locks as soon as the app leaves the screen.** A kid's
  session survives up to 10 minutes in the background; after that the app
  asks who's playing again. Coming back sooner keeps the same kid (and logs
  attendance again if a new day has started).
- First launch sets up the parent (name, avatar, PIN entered twice); the
  parent then adds kids (name + avatar) from parent mode.
- **PIN:** 4 digits, stored as a salted hash. Wrong guesses lock the PIN pad
  for 30 s after 3, 2 min after 5, and 10 min after 7 or more (survives
  restarts). **Forgot PIN?** uses the iPad's own Touch ID / Face ID /
  passcode, then sets a new PIN.
- **Kids can be edited** (name, avatar) and **archived**: hidden from
  "Who's playing?" with all progress kept, and restorable. Deleting a kid
  forever is a separate, confirmed action on an archived kid.
- **Sessions** are recorded for every player (who, game day, start, end) so
  the parent stats (§5.2) have usage history from day one.
- Parent home shows the day-start rule; build details ("Diagnostics") are
  tucked away in a collapsed section.
- Children never compete with each other (no head-to-head rankings for now).
  The only competition is **kid vs. grown-ups** (§3.8).

## 3. Child mode

### 3.1 Explore mode
- Free-panning, zoomable world map ("worldview pane"), drawn by the app —
  **no built-in country labels**, so the map never gives quiz answers away.
- Tap any country to see a card with: name, capital, flag, approximate
  population, top 1–3 languages, 1–3 major landmarks.
- **Spinning the world (prototype, to be judged on the iPad):** the map
  starts centred on 0°, as always. Dragging sideways with the whole world
  showing turns it, so the Pacific can be in the middle; zoomed in, a drag
  pans, and turns the world only once it reaches the edge. The house button
  goes back to the usual view, and the globe button turns to the Americas,
  Europe and Africa, Asia or the Pacific. A quiz turns the map only when its
  countries would be split by the edge and fit in 140° of longitude (owner
  decision, Dec 2026: Oceania does, Japan and the USA don't); a sliver
  of one country (Russia's tip) doesn't count. Turning
  draws simpler outlines, then the detailed ones once it stops; with Reduce
  Motion the buttons jump instead of turning. VoiceOver says which side of
  the world a turned map is centred on.
- When zoomed in far enough, show major rivers, lakes, mountain ranges,
  peaks and deserts, with their names. Bigger features appear first
  (Natural Earth's own zoom hints).
- The selected country's capital is marked with a **star** (every capital,
  where a country has more than one), and its **landmarks are pinned**, at
  any zoom. Landmarks of other countries stay hidden so the map isn't
  cluttered.
- The card has a **read-aloud** button and shows population as a picture
  (one to five people) for kids who can't read numbers yet.
- Low word count, large child-friendly fonts.

### 3.2 Quiz mode
- The parent pre-selects a region or a custom set of countries — usually
  through the family **quiz queue** (§5.4), which picks **today's quiz**.
- The map zooms to that set; target countries get a coloured border.
- The child picks targets **in any order**; no timer.
- A corner counter shows how many countries are left.
- **Names stay hidden until earned:** landmark pins and the names of
  rivers, lakes, ranges, peaks and deserts are hidden in quiz mode (the
  rivers, lakes and peaks themselves still draw). Once a country is guessed
  correctly, the names inside it appear, and its landmark pins too (as a
  reward; no need to select it). A feature belongs to the country
  its label sits in (so Lake Geneva's name shows with France).
- Question types per country:
  1. Country name
  2. Capital
  3. Language (see below)
  4. Flag (see 3.3)
- **Answering (name, capital and language):** pick from four big buttons. The wrong
  choices are two nearby countries and one from far away (or their capitals;
  see *The four buttons* below), never one already answered in this quiz (its
  name is on the map). City-states named like
  their capital (Singapore, Monaco) are still asked for it; the same answer
  is fine. Countries with several capitals are asked for the one schools teach
  (listed first: Pretoria, Mbabane, Malabo, La Paz). Every button and the
  question can be read aloud. **One try per question:** the right answer
  is then shown either way, and a miss earns nothing; to do better, retake
  the quiz or try the missed ones (§3.4).
- **"Try the missed ones"** (owner's decisions, 28 Dec 2026; this replaces
  the earlier one, that there is no separate round for misses): when
  anything isn't fully right, the end screen has a button for a try of only
  those questions, "so close" flags included.
  - It is the quiz's next try: it uses that try up, and earns its value (¾,
    ½, then just for fun). The button shows the coins.
  - The end screen then shows **the whole quiz as it now stands**, with
    stars to match, so the stars can go up. The points shown are only what
    this try won. The map shows the rest of the quiz as done throughout.
  - As it stands means each question's latest result, except that a "so
    close" flag that comes out worse **keeps the better result**. A try at
    the whole quiz starts afresh (`quiz_standing` in core/src/standing.rs).
  - Left part-way, it carries on with the same questions. "Play again" on
    the home button is always the whole quiz.
  - Once today's quiz has changed (11 pm), it's too late: the end screen
    says so and stays.
  - If nothing came out better, the end screen says "Good try! Those are
    tricky ones." whatever the stars, which are the whole quiz's.
  - For kids who can't read yet: once they've used a speaker button, the end
    screen also reads out the stars and what the orange button does.
- **The four buttons** (owner's decision, Dec 2026; built, `question_choices`
  in core/src/choices.rs): in every multiple-choice question, flags picked
  from four included, the right answer, **two neighbours and one random pick
  from well outside the area**, so there's one a kid can rule out. For
  Guinea-Bissau's flag: Guinea, Gambia and, say, Uruguay. No setting.
  - *Neighbours* are the nearest countries by distance (two of the nearest
    eight), whether or not they share a border. For languages, see below.
  - *Well outside the area* is more than 15% of the map's width away (about
    6,000 km at the equator), or 1.5 times as far as the eighth nearest
    country if that's more (Australia, Tonga). Distance wraps around ±180°.
  - The random pick follows the same rules as any wrong answer: independent
    countries only, no look-alike flag, no capital that's arguably right, no
    language spoken there. No two wrong flags are look-alikes either
    (the groups are in core/src/choices.rs; Egypt, Iraq and Yemen are one).
  - Its place among the buttons is as random as the others'.
  - Late in a long quiz: once the nearest eight have been answered, the next
    nearest take their place. If no far-away country is left, a third neighbour
    is offered, and with too few countries left there are fewer buttons.
  - A question shows the same buttons each time it comes up in a sitting. A
    wrong one changes only once its own country has been answered.
- **Language** ("Which language do lots of people speak in Chad?"; owner's
  decisions, Dec 2026; built, `question_choices` in core/src/choices.rs):
  - **Several answers are right:** every language on the country's card (up to
    three, the most widely spoken first) counts, whether it's official, a
    former colonial language still in use, or local. The first one is always
    among the four buttons, and one more right one may be. All the right
    buttons turn green afterwards, a ring marks the kid's pick, and the
    verdict names every language on the card.
  - Other languages heard there (§4) are never offered, so a kid is never told
    a language is wrong where people do speak it. Nor is one too close to
    call (Dari in Iran, Croatian in Serbia).
  - Wrong answers are the nearest countries' main languages, then well-known
    ones where the neighbours share a language (much of Latin America), and
    one main language from far away that's on no card nearby. That one is
    always wrong: a second right answer takes a neighbour's place.
  - Places where nobody lives aren't asked.
- On the map, a country still to do has a bold blue border, and the one
  being asked is white with a heavy dark edge. A finished one shows its name
  and is filled by its result, with a badge of its own shape, and a key lists
  the results on the map:

  | result | when | fill |
  |---|---|---|
  | All right | every answer right | green |
  | So close | nothing missed, at least one only nearly right | light yellow-green |
  | Some right | something missed; half or more right or nearly | yellow |
  | To learn | under half right or nearly, but something | orange |
  | All wrong | nothing right or nearly | red |
- **After a wrong name or flag**, the country that was picked is outlined and
  named on the map until Next, in the quiz or not; if small, it and the right
  one each get a ring. (Capitals and languages mark none.) If it isn't
  clearly on screen, because it's far off or under the card, the **map moves to show both countries** in the space the card leaves, zooming
  out as far as it must but never in, and turning the world only if its edge
  runs between them (owner decision, Dec 2026; built, `view_of_mistake` in
  core/src/map/reveal.rs). If it's already clear, the map stays still: at
  least two thirds of its main landmass shows, or it's a big neighbour whose
  land fills a twentieth of the open map with room for its name (Russia, seen
  from Estonia). Next goes back to the view the kid had. With Reduce Motion
  both moves are jumps.
- **A right answer gets a cheer** (owner's decisions, Dec 2026): one of
  "Yes!", "You got it!", "Super!", "Hooray!", "Well done!" and "Nice one!"
  (never the same twice in a row), the fact ("That's Egypt.") and the points,
  on a green panel with a one-second burst of sparkles (none with Reduce
  Motion). No sound. The card keeps room for the verdict from the start, so
  nothing moves when the answer is checked, unless that would make it scroll
  (large text); a drawn flag's card still changes.
- **What to do** (owner's decision, Dec 2026): each new sitting opens with
  "Tap a country with a blue line to start", until the kid picks a country.
  After 8 seconds with nothing touched and no question open, "Tap a country
  with a blue line, or tap 'Find one for me'" shows and that button gets a
  yellow ring.
  Both have a read-aloud button.
- **The app speaks by itself** (verdicts, the reminder) only once the player
  has used a read-aloud button in that sitting: speech plays even on silent.
- **"Find one for me"** jumps to a country still to do, for tiny islands
  and city states that are hard to find or tap.
- A quiz left part-way **carries on** where it stopped when reopened the
  same day. Finishing shows stars (three for 90% right, two for 60%, one
  for anything right), how many were right and the points earned.
- **A "so close" flag counts towards the stars by its share** (owner's
  decision, 28 Dec 2026): a mirror image as ¾ of a right answer, the right
  colours as ½. So 2 right and a mirror image is 91.7%, three stars. The
  kid's board uses the same rule (§3.6; `credit_stars` in core/src/quiz.rs).
  "So close" still has its own count ("2 right · 1 so close"), and parent
  stats stay strict (§5.2).
- Kids open today's quiz from their top bar; parents from parent home.
- **Every answer is confirmed** (beta feedback, Nov 2026: stray taps were
  answering): tapping a name, capital, language or flag only selects it (outlined);
  "Check my answer" sends it. The button reads "Pick an answer" and can't be
  used until something is selected.

### 3.3 Flag drawing
Escalating help, from hardest to easiest:

1. **Freehand** — draw the flag with Pencil or finger. The pad has an
   "Add outline" button that lays the flag's shapes over the canvas as
   dashed tracing lines (no point penalty).
2. **Multiple choice** — half the points; **no penalty to stats**.

Built in steps (owner decision, Nov 2026): multiple choice first (pick the
flag from four, wrong answers as in §3.2, look-alikes that can't
be told apart at button size — Monaco/Indonesia, Chad/Romania/Andorra/Moldova, Colombia/Ecuador/Venezuela, El Salvador/Nicaragua/Honduras, Slovakia/Slovenia/Russia, Mali/Senegal/Guinea, Netherlands/Luxembourg, Ireland/Côte d'Ivoire, Australia/New Zealand, Jordan/Palestine/Western Sahara, Egypt/Iraq/Yemen — never shown
together), then the layout outline, then freehand, then parent review (5.3).
The four flags show no names until the answer is entered, even the one the
kid has selected (that gave the answer away; fixed Nov 2026); then each says
whose flag it is.
Step 2 (layout outline), as first built (Nov 2026, since replaced by the
tracing outline): the kid picked the flag's shape from six, tapped a colour
from a nine-colour paint box (red, maroon, orange, yellow, green, light blue,
blue, white, black) and tapped each part to fill it. The shapes and colours of
~160 flags stay in tools/flag-layouts.txt: they draw the tracing outline and
tell the grader where the emblem is. tools/check-flag-layouts.py checks them
against the flag pictures (from flag-icons; one it has wrong or not yet
right, like New Caledonia's, is replaced in tools/flags/), including which way a diagonal band runs
(Trinidad and Tobago's runs the other way from Tanzania's). Flags no outline
can describe (Union Jack ensigns, the USA, Nepal, South Africa, …) have no
tracing outline.

(Beta feedback, Nov 2026: the separate outline step, "Use an outline", was
removed. Its shapes became the tracing outline on the freehand pad. Outline
drawings made before then still show in parent review.)

Step 3 (freehand) is how every flag question now starts: "Draw the flag of
X!" opens a drawing pad (paint box, three brush sizes, draw or fill, add
outline, undo, clear; every tool at least 64 points so small fingers hit
it). **Fill** works like a paint bucket: tapping fills the area around the
tap up to the lines drawn, other colours, and the tracing outline if it's
showing (it used to fill the whole canvas, even behind a line across it).
Fills sit behind the lines. Grading (core/src/freehand.rs) shrinks the drawing and the real flag
to a 48×36 grid and compares paint-box colours: emblems and detail (where the
real flag differs from its outline, and colours under 6% of the grid that
aren't main colours of the flag) are never graded; a pixel matches if the colour is anywhere in the real flag's
3×3 neighbourhood; close shades count. Right = 75% of graded pixels match,
every main colour covers half its area, and no big patch is a colour the flag
lacks (outside the emblem). A flag's **main colours** are those covering 6%
of its picture at full size, so a thin band that blurs away on the grid
still counts. (Emblem colours on flags with no outline are hinted but needn't
be drawn: Brunei's crest, Cambodia's temple, Kiribati's sun, Eswatini's
shield.) The rule for
flags of many thin stripes applies to Greece, Liberia, Malaysia, Uganda,
Uruguay, the US and Zimbabwe only. The help is "Pick it from four instead", a
button as big as "Start drawing". Under each is what it can earn on this try,
in points ("up to 15 points", "7 points"; nothing on a just-for-fun try).

**Colour hint** (owner's request, Nov 2026): a "Show colours" tool on the
pad, next to "Add outline", with "then up to 11 points" beside it. It asks
first ("Show the flag's colours? This flag will then be worth up to 11
points, not 15."). Once shown, the flag's main colours (6% of the flag or
more, so small details aren't given away) get a star in the
paint box and the other colours fade; they can all still be used. It can't
be hidden again, and it stays used for that question if the kid leaves the
pad and comes back, or picks the flag from four instead. It also stays used
for the rest of that try if the kid stops the quiz or the app closes before
answering (owner's decision, Dec 2026: stopping and reopening used to give
the full points back); the next try starts without it. It's saved as the
colours are shown, and so is having had the tracing outline. The drawing
remembers it (`FlagSketch.colourHint`), so parent review rescores with it.
The main colours come from the Rust core (`flag_main_colours`).

A debug self-check (launch with
-flagSelfCheck) confirms every flag picture passes as its own drawing, every
outline passes without its emblem, and a blank canvas never does.

Grading:
- Automatically graded on colours and approximate placement.
- Very lenient on emblems and other hand-drawn detail (owner: *especially*
  lenient on emblems and anything hard to draw).
- **Part credit** (owner's rule, Nov 2026), on top of the attempt factor:
  - a **mirror image** of the right flag (flipped left-to-right, like France
    drawn backwards, or upside down) earns **¾** of the points;
  - **all the right colours** in the wrong places (every main colour of the
    flag over at least 60% of its area, so a dab of each isn't enough, and no big patch of a colour the
    flag doesn't have) earns **½**. The emblem doesn't count here either: a
    colour is measured outside the emblem only, so one that's only in the
    emblem needn't be drawn (owner's call, Nov 2026).
  A mirror image earns ¾ even when it's another country's flag (Ireland
  drawn backwards is Côte d'Ivoire; Poland upside down is Indonesia):
  owner's call, Nov 2026.
  A partly right drawing isn't counted as right in stats; the card says
  "So close: it's a mirror image!" or "All the right colours!" with the
  points.
- Because emblems and close shades aren't marked, a few flags that differ
  only there pass for each other (Netherlands/Luxembourg, Peru/Canada,
  Romania/Chad/Moldova, Austria/Latvia). That's the leniency the owner asked
  for; parent review (5.3) is where to catch those.
- Every drawing and its automatic verdict is saved for parent review (5.3).

### 3.4 Scoring

| Attempt at a quiz | Points per correct answer |
|---|---|
| 1st | full |
| 2nd | ¾ |
| 3rd | ½ |
| 4th+ | 0, just for fun (still recorded in stats) |

(Owner's change, Nov 2026; it was full, ½, ¼.)

**Kids never see a fraction** (owner's decision, Dec 2026). What a try is
worth shows as coins out of four on their home button and end screen (4, 3,
2, then "Just for fun"; `attempt_worth_quarters` in core/src/scoring.rs), and
in words for VoiceOver ("most of the points"). Flag help shows real points
(§3.3). Parent screens keep the fractions.

- An **attempt is one quiz sitting**. Every question is scored again on each
  retake, including ones already answered correctly. The extra points from
  retakes are intended; the parent prices rewards to offset them. Trying
  the missed ones (§3.2) is an attempt too, but asks and scores only those.
- Attempts are counted **per time the quiz comes up** in the queue (§5.4):
  when a quiz comes back around, its attempts reset to the 1st (full points).
- Flag multiple choice halves the points for that attempt, on top of the
  attempt factor (e.g. 2nd attempt + multiple choice = ⅜). A partly right
  drawing (§3.3) multiplies in the same way.
- The flag **colour hint** (§3.3) costs a quarter off the top: the question
  is then worth ¾ of its points, and every other factor (attempt, multiple
  choice, part credit) comes out of that. A 100-point flag with the hint:
  75 if right, 56 for a mirror image, 37 picked from four; on the 2nd
  attempt with the right colours, 100 × ¾ × ¾ × ½ = 28. Rounded down once,
  at the end (`points_with_help` in core/src/scoring.rs).
- Fractions round down, but a correct answer on attempts 1–3 always earns
  **at least 1 point** (unless the parent set the question to 0).

### 3.5 Rewards shop
- Spend points on parent-defined rewards (often real-world, e.g. ice cream).
- Redemptions are logged for the parent.
- A parent sets each reward's name (up to 40 letters), picture (from a set
  of emoji) and cost (1–10,000 points). Taking one out of the shop asks
  first and can be undone ("Put back"); what was already bought keeps its
  name and cost.
- A kid's balance is everything their answers have earned, less what
  they've bought. Parents have no balance (§3.8). It can go below zero
  (§5.3: a parent marks a drawn flag wrong after its points were spent);
  later points pay that back first. The kid sees 0, never a debt; parents
  see the real figure next to each kid.
- The kid confirms before spending ("Spend 15 points on Sticker?"), then
  sees "Show a grown-up to get it." What hasn't been handed over yet is
  listed in the shop as waiting for a grown-up.
- Parent home opens with **Waiting for you**, when there is anything: a row
  for each bought reward not handed over (it opens Rewards) and one row for
  new flag drawings (§5.3). With neither, the section isn't there.
- In parent mode, Rewards lists what's waiting (a badge shows how many),
  with **Given** to mark it handed over and **Undo** to cancel it and give
  the points back. A reward marked given by mistake can be swiped back to
  waiting from History (its points stay spent).

### 3.6 Personal board (not a competition)
Shows the child's own:
- Total score
- Day streak
- Strongest countries
- Strongest continents
- Most improved area / continent / country over the last 30 days

How it works (owner's decisions, Dec 2026; built, `personal_board` in
core/src/board.rs):
- **Where:** the kid taps their avatar or name in the top bar. Only that
  kid's answers are read; kids never see each other's scores. Every tile
  can be read aloud.
- **Total score** is every point ever earned (a trophy), with "+N this
  week" (the last 7 game days). It isn't the shop balance, which keeps
  its bag and "to spend".
- **Day streak:** "Streak: 3 days · Best: 12 days", by the forgiving rule in §3.7.
  With no streak the board says "Play today to start a streak!", never a
  red 0.
- **Strongest** is first-try accuracy: only answers from the first sitting
  each time a quiz comes up (a retake comes straight after the first try).
  A nearly right drawn flag counts by its share (¾ or ½), as for the end
  screen's stars. A country ranks after 3 such answers, a continent after 6 from at least 2
  countries; the board shows the top 5 countries and top 3 continents with
  1–3 stars (§3.2's 90% / 60%), and only places with something right
  or nearly.
  Kids see stars, never percentages.
- **Most improved** compares first tries in the last 30 game days with the
  30 before, needing at least 3 answers in each. For each of area (the
  quiz-sized regions, e.g. "Balkans"), continent and country it names the
  biggest gain that shows as more stars ("You got better at Africa!",
  stars before → after). Nothing improved: the tile isn't shown.
- **Empty board:** a new kid sees friendly words on each tile ("Play a quiz
  to fill your map!"), not zeros.
- Kid vs. grown-ups (§3.8) adds its tile after the kid's own tiles, only
  once a grown-up has played a quiz the kid played.

### 3.7 Attendance gauge
- Shown next to the child's name.
- Counts days the child **picked their profile** in the last 7 days, capped
  at 5. Parent sessions never count.
- A day starts at **11 pm US Eastern time** (America/New_York, so it follows
  daylight saving), wherever the iPad is. The day streak uses the same
  definition.
- The **day streak** counts days played, and up to 2 missed game days in a
  row don't break it (rest days are fine, as the 5-of-7 cap says); 3 do.
  Today isn't missed until it ends. The kid's top bar and the board (§3.6)
  show the same streak ("4-day streak!"). (Owner's decision, Dec 2026.)
- The gauge fills up and gets "hotter" in colour as it approaches 5.

### 3.8 Kid vs. grown-ups
- Parents take the **same quiz** as the kids: the family queue (§5.4) gives
  everyone the same quiz of the day. It plays exactly as it does for a kid.
- After a quiz, and on the personal board, the kid sees **their score next
  to each parent's** on that same quiz, e.g. "You 42 · Dad 38 · Mom 45",
  with a celebration when they beat a parent.
- Comparisons use **first attempts only** (a retake can't beat a parent's
  first try, and vice versa) from the same time the quiz came up, shown as
  points and as % correct.
- Parent scores are for comparison only: parents have no reward balance,
  never count toward attendance, and are left out of the kids' stats (§5.2).
- Kids never see each other's scores.
- **Later:** a points multiplier or special rewards when a kid beats a parent.

How it works (owner's decisions, Dec 2026; built, `kid_vs_grownups` and
`versus_board` in core/src/versus.rs):
- **Hidden unless a grown-up played.** Grown-ups are assumed not to play,
  so nothing shows until one has finished a first try at that quiz, the
  same time it came up. A grown-up who hasn't is left out (never "0" or
  "not played yet").
- **First tries:** each player's 1st sitting in that run; a retake or an
  unfinished first try doesn't count (one with every question answered is
  finished, even if the app was closed before "Next"). A grown-up's first
  try at an older version of the quiz (edited before any kid answered:
  other countries, kinds of question or points) doesn't count either, nor
  does an archived grown-up's.
- **Beat** means more first-try points. A tie is "You tied with Dad!", with
  no big celebration. Part credit earns its points but isn't right.
- **End screen** (after the kid's first try only): the kid first, then each
  grown-up who played, oldest profile first (not ranked), each with points
  and "8 of 10 right" (counts, not percentages, on screen and read aloud;
  VoiceOver says the percentage too). Beating a grown-up shows a short
  burst of stars once and "You beat Dad!" (a still trophy with Reduce
  Motion); behind says "Mom is 3 points ahead. Try to beat them next quiz!", with no
  red. Read aloud with the rest of the end screen.
- **Board:** a "Me vs. grown-ups" tile with the latest quiz a grown-up
  played too, and "You've beaten a grown-up on 3 quizzes!" (hidden at 0).
- **Grown-ups** start the quiz from parent home → Quiz of the day. Their end
  screen says "Your first try is the score the kids try to beat. Grown-ups'
  points are just for comparing: they don't go to the shop." in place of
  what the try was worth (on a retake: "Only your first try counts against
  the kids.").

## 4. Data & content

- Map geometry: Natural Earth (public domain) — countries, rivers, lakes,
  mountain ranges, deserts, populated places.
- Flags: open-source SVG flag set (MIT-licensed or similar).
- Country facts: Wikidata (CC0), bundled with the app and refreshed when online.
- Languages: the card lists up to three, the most widely spoken first, keeping
  official and still-used colonial ones (hand-checked, with the reason in
  `tools/facts-overrides.json`). `languagesHeard` lists others spoken there,
  from Wikidata plus hand additions; only the quiz uses it. Close names are
  shown as one (Chinese, Arabic, Quechua). Sign languages are left out.
- Landmarks: UNESCO World Heritage Sites from Wikidata, ranked by how many
  Wikipedias cover them, with hand-picked lists for ~55 well-known
  countries. Sad or heavy sites (memorials, camps, prisons) are never picked
  automatically.
- Everything needed for explore and quiz modes ships with the app.
- **Borders and disputed places** (Dan's decisions; the map otherwise follows
  Natural Earth's default, de facto borders):
  - **Crimea is part of Ukraine** (moved from Russia by `mapgen`'s TRANSFERS
    table, with a test).
  - **Western Sahara**: the Moroccan-administered part is shown as Morocco;
    the strip east of the Berm stays "Western Sahara".
  - **Israel and Palestine** may both list Jerusalem as a capital
    (Israel: Jerusalem; Palestine: East Jerusalem, Ramallah).
  - **Taiwan** is shown as its own country with its capital, Taipei.
  - Other disputed places (Kosovo, Northern Cyprus, Somaliland) are shown as
    in Natural Earth / Wikidata.

## 5. Parent mode

### 5.1 Setup
- Assign point values.
- Create rewards and their point prices.
- Choose regions or custom country sets for quizzes (via the family quiz
  queue, §5.4).
- The app suggests areas to practise based on what each child is forgetting
  (below).
- Add, edit and archive other parents (§2).

**Practice suggestions** (owner's decisions, 28 and 29 Dec 2026;
`practice_suggestions` in core/src/practice.rs):
- **Where:** "Practise next", near the top of a kid's page (§5.2), whatever
  place the page shows. Kids don't see it: to them it's an ordinary quiz
  called "Practice: Balkans", worth the usual points.
- **When something is being forgotten:** each question (a country's name,
  capital, language or flag) goes by its **first try** each time a quiz asked
  it; a retake comes straight after seeing the answer.
  - Right: it rests 7 game days, then 14, 28, 56 and at most 112 for each
    time in a row. Twice in one game day is one time.
  - Missed, "so close" included: it's due the next game day, or 3 days after
    the last retake if that put it right. The next right answer starts
    again at 7.
  - Example: Serbia's capital, right on 1 March, is due on the 8th. Right on
    the 10th, it's due on the 24th. Missed on the 25th and right on a
    retake that day, it's due on the 28th.
  - Answers dated later than today (the clock was ahead for a while) don't
    count until that day.
  - What was never asked isn't suggested: that's new, not forgotten. Answers
    from quizzes since taken out of the queue still count.
- **A suggestion is a quiz** for one area, of 3 to 10 countries, the longest
  overdue first; what's due in areas with fewer than 3 goes into one "From
  all over", if that makes 3. At most three per kid: the areas with the most
  to practise first, "From all over" last. Otherwise, "Nothing to practise
  right now.", and a line saying what it takes for one to appear.
- **What it asks:** a quiz asks the same of all its countries, so it asks
  each kind of question due for at least 3 of them. A country that needs none
  of those waits for a later suggestion, and the next most overdue takes its
  place. If no kind is due for 3, it asks only the kind due for the most, and
  all of them stay in. Something due for a country in it may still wait: the
  row says which kinds do, as a country can be listed as missed for one.
- **Set up quiz** opens the quiz editor filled in; nothing is added until
  "Add", and then the page says it was. Two switches there are on for
  suggestions and off otherwise: **Play it next** (right after today's quiz,
  not at the end) and **Play it once** (§5.4).
- **No near-copies:** if a quiz in the queue already asks three quarters of
  the same questions, the row says when it comes up, with "Play it next"
  instead. With a full queue, that's all a suggestion can offer.
- Everyone plays the same quiz, so one suggested for one kid is for the
  whole family; the page says so.

### 5.1a World map
- Parents can open the same explore map as the kids (with country cards),
  from parent home.

### 5.2 Stats & review
Pick a region, see each child's strengths and weaknesses. There are far more
stats here than in child mode:
- First-try accuracy per country, split by question type (name/capital/language/flag).
- Commonly confused pairs (e.g. Niger ↔ Nigeria).
- Memory strength and decay over time.
- Mastery heatmap of the region.
- Trends: accuracy, streak history, points earned vs. spent.
- Answer speed — recorded silently, never shown to the child.
- Hint usage: how often the tracing outline / colour hint / multiple choice were needed for flags.

How it works (owner's decisions, Dec 2026; built, `kid_stats` in
core/src/stats.rs):
- **Where:** tapping a kid in parent home opens their page. Edit and Archive
  are at the bottom, and Archive asks first. Kids are never put side by
  side, and grown-ups have no stats page (their answers never count here).
- **One place and one time at a time:** a region from the quiz editor, a
  whole continent, or everywhere; and all time or the last 30 game days. It
  opens on the region the kid answered most recently.
- **Repeat tries matter.** A kid often plays a quiz two or three times, so
  each question (a country's name, capital, language or flag) is followed through its
  tries each time the quiz comes up:

  | Tries | Label |
  |---|---|
  | right every time | Knew it |
  | missed, then right to the end | Picked it up, on try N |
  | missed on the last try, after more than one | Still learning |
  | right first, missed later | Wobbly (the first may have been a guess) |
  | missed, not tried again | Missed once |

- **Did it stick?** When a question that was picked up comes back on a later
  game day, that first try says whether it **stuck** or **slipped**. A
  retake comes straight after seeing the answer, so this is the best sign of
  learning. The lists go by the **last** time it came back, so they say how
  things are now; a country's own page shows how it went after each pickup.
  The last 30 days list what came back in them, even if it was picked up
  earlier.
- **Learning** lists questions, not whole countries: **picks up quickly**
  (one miss, then right on try 2), **takes longest** (missed on at least two
  tries, most misses first), and what stuck or slipped.
- **Mastery:** strong (90% or more), getting there (60%), needs practice,
  "not enough yet" or "not asked yet". The cut-offs are the stars' (§3.2). A
  switch shows it from **first tries**, or **after practice** (the last try
  each time the quiz came up). Each question counts once each time the quiz
  comes up, however many retakes. A country needs 3 answers, a region 6 from
  at least 2 countries. Question types are shown as plain counts, unlabelled.
- **Right** is strict, unlike the kid's stars: part credit isn't right and is
  shown as "so close"; a flag picked from four counts as right.
- **Mix-ups:** two countries confused at least twice, either way round,
  across names, capitals and flags picked from four, on **any** try. Drawn
  flags are left out: a drawing doesn't say which flag was meant. So are
  languages: many countries share one, so a wrong pick isn't a mixed-up country.
  A far-away button picked by mistake counts like any other: it's a different
  country nearly every time, so a random slip rarely makes a pair twice.
- **Trend:** first tries in the last 30 game days against the 30 before,
  with at least 6 answers in each. Under 5 points either way is "about the
  same".
- **Map and list:** each country has a colour **and** a badge, and the list
  under the map says the same in words. Where badges would overlap (small
  neighbours, zoomed out), the biggest country's shows until you zoom in.
  Tapping a country in either shows its questions, try by try. A territory
  is listed only once it's been asked.
- **Flag help:** how often flags were picked from four, had their colours
  shown, or used the tracing outline. The outline, and the colour hint when
  the flag was then picked from four, are saved from schema V8 on; older
  answers say "not recorded", never "no".
- **Answer speed** keeps being saved, but isn't shown: it includes drawing
  time and any time the iPad was put down.
- **Later:** week-by-week charts, and memory strength and decay over time.
  The practice suggestions (§5.1) go by when each question is due instead.

### 5.3 Drawing review
- Browse every flag drawing with the app's verdict. (Built: parent home →
  "Flag drawings". Every freehand and outline drawing is saved with its
  answer — SwiftData schema V5 adds `FlagDrawing`, V6 its part credit — and shown next to the
  real flag, newest first, filterable by kid, "marked wrong" and "changed
  by you". "Change" marks it right or wrong, or goes back to the app's
  verdict; the answer is rescored straight away. A partly right drawing
  shows "Mirror image: ¾ points" or "Right colours: ½ points"; marking it
  right gives full points, wrong takes the part away, and going back to the
  app's verdict restores the part. A drawing made with the colour hint says
  ", colours shown", and its quarter stays off whatever the verdict: the
  parent judges the drawing, not the help.)
- A drawing is **new** until a grown-up opens "Flag drawings": drawn by a
  kid who isn't archived, since the last time it was opened on this iPad,
  and with no verdict from a parent. It's remembered per iPad, not per
  grown-up, and opening the screen counts for every drawing on it. Drawings
  from before this was added don't count as new.
- Override any verdict and award any lost points. An overturned answer earns
  what that question was worth on that attempt, so each answer stores its
  scoring inputs (base points, attempt, multiple choice) when it's made.
- A reward balance may go negative (e.g. after an override is reversed);
  most rewards are redeemed outside the app, so this is an accepted edge case.
  The kid sees 0, and later points pay it back first (§3.5).

### 5.4 Quiz queue
So a parent can set up practice ahead of time (e.g. before work travel):
- **One family queue** of up to 20 quizzes, shared by every kid and parent.
  A queued quiz is a region or custom set of countries plus its question
  types and point values.
- The front of the queue is **today's quiz** for everyone. At the start of
  each game day (11 pm US Eastern, §3.7) the queue moves on to the next quiz
  **if at least one kid attempted** the current one. A kid has attempted it
  as soon as they answer one question. That means a kid who answers once
  and stops still moves the queue on for a sibling who hadn't played yet;
  that edge case is accepted (Dan's decision). If no kid did, the same
  quiz stays up, so a missed day never skips a quiz. Parents' attempts
  don't count, so a parent can never use up the kids' quiz.
- A kid who doesn't attempt a quiz before it moves on simply has **no entry**
  for it: no score, no zero, and nothing counted against them in stats. They
  meet it again the next time the queue wraps around.
- At the end of the queue it **starts over from the top**. Quizzes added in
  the meantime go on the end, so they're played before it wraps around.
- **A quiz can be played once** (a switch in the editor, off unless it's a
  practice suggestion; `queue_step` in core/src/queue.rs). It leaves the queue
  when the queue moves on from it, so only once a kid has answered in it:
  **any** kid, as for the queue itself, even if it was suggested for a sibling
  (owner's decision, 29 Dec 2026). The quiz after it comes up; if it was the
  only one, there's no quiz until a parent adds one. Its results stay.
- "Play it next" puts a quiz **right after today's** instead of at the end.
- **Each time a quiz comes up again it's a fresh start:** attempts reset to
  the 1st, worth full points (§3.4).
- Parents can add, edit, reorder and remove queued quizzes and see which one
  is today's and which comes next. Today's quiz stays today's whatever is
  reordered or added, and **once a kid has answered a question in it, it
  can't be edited, removed or swapped until the queue moves on** (opening
  it without answering, or a parent trying it, doesn't lock it). Before
  that a parent may still fix or remove it (removing it brings up the quiz
  that takes its place; removing the last one wraps to the first), or make
  any other queued quiz today's instead (it comes up as a fresh run; the
  queue carries on from there). This replaces the earlier rule that changes only took effect from
  the next game day (Dan's decision).
- The day comes from the iPad's clock. Setting the clock back never moves
  the queue on; setting it forward can (a family app: parents can see it in
  the history).
- The first quiz added to an empty queue is today's quiz straight away.
- A quiz is built from **one or more whole regions** or any hand-picked set (from a
  list, or by tapping countries on a map that shows country names),
  territories included if wanted. Regions are quiz-sized groups of at most
  14 independent countries, based on the UN sub-regions with the big ones
  split (e.g. Caribbean, Central America, Balkans, Arabian Peninsula,
  West Africa: Gulf of Guinea).
- **New quizzes ask for the flag by default**, worth 15 points (name and
  capital stay 10). (Beta feedback, Nov 2026: flags used to be off, at 20.)
  The language question is off until a parent turns it on for a quiz, worth 5.
  Quizzes from before it existed have it off, so nothing about them changes.
- **Random quiz**: "Pick at random" in the quiz editor picks a chosen
  number of countries (1–40, default 10) from one region at random
  ("Neighbours"), one continent at random, or anywhere. Only regions or
  continents with enough countries are picked; if none has enough, the
  biggest is used whole. "Pick again" rolls a new set. The quiz is named
  "Random: <region or continent>" unless the parent named it. Self-governing
  countries only, as for whole regions. The picking is the Rust core's
  `random_quiz` (seeded, so it's unit-tested).
- **Shuffle**: the queue's toolbar has a Shuffle button (three quizzes or
  more) that puts the queue in a random order after a confirmation.
  Today's quiz stays today's; the rest of the cycle follows the new order.
- An empty queue means no quiz of the day (explore mode still works). Parent
  home then shows "No quiz today. Add one to the queue." as a button that
  opens the quiz editor.

## 6. Open questions

- Sync design once there is more than one device.
- Licensing if the app is ever sold (currently MIT).

## 7. Design notes (data model sketch)

How the v0.4 features fit the on-device data (SwiftData, versioned schema):

- **Saved data is never wiped.** A store that can't be read at all is moved
  aside (kept next to the new one, and parent home says so). A store from a
  newer version of the app (an older build installed over it) is left as it
  is: the app shows "Please update Mi Mundo" instead of letting anyone set
  up over it. Each schema version has a committed store fixture that the
  migration tests open.

| Model | Key fields | Notes |
|---|---|---|
| `Profile` | role (parent/child), name, avatar, PIN, archivedAt | Already exists; multiple parents need no schema change. |
| `QuizSet` | id, title, country codes, question types, point values, position, createdBy, removedAt, played once | One quiz in the family queue (max 20), ordered by position. Removing it sets `removedAt` so old attempts can still name it. (Built; there is no separate `QueueEntry`.) |
| `QueueRecord` | current quiz, position, run number, day last checked, attempted by a kid, started by anyone | Single record mirroring the Rust core's `QueueState`. At a new game day it advances only if at least one kid attempted it; each advance starts a new run. The "today's quiz" rule lives in the Rust core (`core/src/queue.rs`) so it's unit-tested. (Built.) |
| `QuizAttempt` | id, profileID, role, quizSetID, run number, game day, attempt number, started/finished, questions asked (empty for the whole quiz; the question count and perfect score cover only these), flags whose colours or outline were shown | One quiz sitting by anyone, kid or parent. Attempt numbers count within a run, so they reset when a quiz comes back around. An unfinished sitting is resumed, not replaced. (Built.) |
| `QuizAnswer` | attemptID, profileID, country, question type, chosen and correct answer, correct, base points, attempt number, multiple choice, flag help shown (outline, colours), points awarded | Scoring inputs stored per answer (§5.3). A kid's first answer marks today's quiz as attempted, which lets the queue move on. (Built.) |

Kid-vs-grown-up comparisons are then a query: first `Attempt` per profile
for a given `QuizSet` and run.
