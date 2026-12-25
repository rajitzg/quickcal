# Taskflow

A minimal, fast task list and planner for macOS and Android, synced through Firebase Firestore.

![Calendar planner](docs/planner.png)

- **Calendar** (Mac / wide windows): see "Calendar planner" below
- **Today**: overdue tasks, tasks due today, and work sessions scheduled today
- **Upcoming**: the next 7 days, each showing what's due and what's scheduled that day, then Later and Unscheduled
- **Projects**: open tasks grouped by project (no project = Inbox). Projects are kept until you delete them, even with no open tasks. The folder button adds a new, empty project; **+** next to a project adds a task to it, and **⋯** renames, recolors or deletes it. Deleting a project moves its tasks to the Inbox.
- **Done**: the 50 most recently completed tasks, which you can reopen
- **Marking done**: tick the checkbox, or swipe a task or session to the right. It disappears at once, with **Undo** in case you swiped the wrong one.
- **Reminders**: notifications before events, work sessions and due tasks (see [Notifications](#notifications)).
- **Calendars**: classes and events from any iCal feed (Google, iCloud, Outlook, Canvas) appear on Today and Upcoming, interleaved with tasks by time. Tap an event to see details or to add a task for it. The event name becomes the task's project, so an assignment for "CS 201" files itself under that class.
- Works offline. Firestore caches everything locally, so edits are instant and sync when you're back online.
- ⌘N / Ctrl+N creates a new task.

## One-time setup

You'll need [Flutter](https://docs.flutter.dev/get-started/install/macos), Xcode (for the Mac app), and Android Studio or the Android SDK (for the phone app).

### 1. Create the Firebase project
1. Go to <https://console.firebase.google.com>, then **Add project**. Google Analytics isn't needed.
2. Open **Build → Firestore Database → Create database**. Choose **production mode** and a region near you.
3. Rules come in step 4, once the app has made your sync key.

There's no sign-in (Firebase Authentication isn't used). Instead, your data is stored under a private **sync key**, and the database's rules allow only that key: anyone without it can't read or write anything. Treat the key like a password.

### 2. Connect the app to it
```sh
dart pub global activate flutterfire_cli
npm install -g firebase-tools   # or: curl -sL https://firebase.tools | bash
firebase login
cd taskflow
flutterfire configure --platforms=android,macos
```
This replaces the placeholder `lib/firebase_options.dart` with your project's settings and adds `android/app/google-services.json`.

### 3. macOS signing
1. `open macos/Runner.xcworkspace`
2. Select **Runner → Signing & Capabilities** and choose **Sign to Run Locally**.

No Apple developer account is needed, and the app doesn't expire. (It needs no keychain access, which is what used to require a team and a 7-day profile.) The network permissions are set in `macos/Runner/*.entitlements`.

### 4. Run it
```sh
flutter run -d macos            # Mac
flutter run -d <android-device> # phone connected over USB with USB debugging on
```
On the first device, choose **First device? Create a new key**, then **Copy rules** and paste them in the Firebase console → Firestore Database → **Rules** → **Publish**. Then press **Connect**. On your other devices, enter the same key: it's under **⋮ → Sync key…**. The key is kept in a file in the app's own folder, so each device asks only once.

**Used the email sign-in version before?** Your key is your old Firebase user ID: Firebase console → **Authentication → Users → User UID**. Enter it on each device and publish the rules with it (the app's **Copy rules** fills it in). Your existing tasks and settings are already stored under it, so nothing moves. You can then turn off Email/Password sign-in in Firebase.

### Installing for everyday use
- **Mac:** `scripts/release-mac.sh` builds the release, installs it in `/Applications` and opens it. (By hand: `flutter build macos --release`, then copy `build/macos/Build/Products/Release/taskflow.app` to `/Applications`.)
- **Android:** `flutter build apk --release`, then install `build/app/outputs/flutter-apk/app-release.apk` on the phone. Or run `flutter install` with the phone connected.

## On Android
**Calendar tab:** the same planner as on the desktop, made for fingers. It opens on 3 days by default; switch to 1 day or the week in the toolbar.
- **Change days:** swipe sideways. The calendar follows your finger and snaps to the nearest day, so a short swipe moves one day.
- **Move a block:** long-press it, then drag. A plain drag scrolls.
- **Resize a block:** tap it to select it, then drag the handles at its top and bottom edges.
- **Block actions:** tap a selected block for Edit task, Mark done, Add another session and Delete session.
- **New session:** long-press empty space for an hour, or keep dragging to set the length.
- **Schedule a task:** the tray along the bottom lists your open tasks, unscheduled ones first. Long-press one and drag it up onto the calendar. Tap a task to edit it.

**Home screen widget:** long-press your home screen, choose Widgets, then **Taskflow**.
- **What it shows:** your next 7 days, i.e. work sessions, deadlines and events from subscribed calendars, in their colors. Today also lists overdue tasks and hides what has already ended. Tap it to open the app.
- **When it updates:** whenever the app changes anything, and about every 30 minutes in the background (Android doesn't allow more often than every 15). Changes made on the Mac show up without opening the phone app.
- **Before the first update:** enter your sync key on the phone once. If the widget says "Open Taskflow to load your agenda", open the app once.
- **If it stops updating:** some phones (Samsung, Xiaomi and others) pause background work for apps you rarely open. Set battery usage for Taskflow to Unrestricted.

## Due dates vs. scheduled time
A task has two separate kinds of dates, and the task editor shows them in separate sections:
- **Due:** the deadline, optionally with a time. It shows in the calendar's all-day row and makes the task overdue once it passes.
- **Scheduled:** any number of work sessions, meaning when you plan to work on the task. Add, edit or remove them in the editor, or drag them around on the desktop calendar. A session after the due date is flagged.

On the phone, Today and Upcoming list each task on the days it's scheduled, as well as the day it's due. A task that's due and scheduled on the same day appears once.

### Time needed and blocking it out
Give a task a **Time needed** estimate in the editor (30m to 8h, or **Other…**). The task then shows how much of that time is **blocked out** in sessions before it's due: a thin bar with "2h of 5h blocked" in the sidebar, the task lists and the editor, and "· 2h/5h" on its deadline in the calendar's all-day row.
- **Green ✓**: fully blocked. **Orange**: due within two days and not fully blocked. Sessions after the deadline don't count, and are listed as "after due".
- **Dragging** the task onto the calendar makes a block sized to the time still needed (up to 3h, at least 30m), instead of 1h.
- **Find time** (the ✨ button next to the bar) proposes sessions for the rest, in free time before the deadline (or within a week if there's none): between 9 AM and 10 PM, around your events and other sessions, one block per day first so the work is spread out. Choose the longest block (1–4h), untick any you don't want, and add them all at once.

## Calendar planner (desktop)
On the Mac (any window at least 700px wide), the app opens on the **Calendar** view, styled after Notion Calendar.

**Layout:** open tasks are on the left, grouped by project, with a week grid on the right. The ☰ button hides the task list to give the calendar more room. In narrow windows, overlapping events cascade, each shifted right a little, instead of being squeezed into unreadable slivers.

**Scheduling:**
- Drag a task onto the grid to schedule a one-hour **work session**.
- Drag the same task again to add more sessions. A task can be spread over as many sessions as you like. Each block shows "2/3", and the task card shows the count, total time and next session.
- Drag a block to move it, including to another day.
- Drag its top or bottom edge to change its length. Everything snaps to 15 minutes.
- Drag on empty space to draw a new block, then type a new task or pick an existing one.
- Drag a block back onto the task list to unschedule it. The session is removed, and the task stays.
- Dragging near the top or bottom edge scrolls the grid.

**Other interactions:**
- Click a block to select it. Double-click to edit the task. Right-click for a menu: mark done, add another session the next day, delete.
- Task deadlines show in the all-day row.

**Calendars:**
- Each project has its own calendar with a color and a show/hide checkbox, listed in **Calendars** at the bottom left.
- The folder button above the task list (or **+** next to **Projects** under Calendars) creates a project before it has any tasks. **⋯**, or right-clicking a project's heading, renames, recolors or deletes it; renaming updates its tasks and sessions too.
- Projects stay listed when all their tasks are done. A project you type into a task is saved the first time it's used.
- Subscribed iCal feeds are listed there as well.

**Keyboard:**

| Key | Action |
|---|---|
| ← / → | Previous / next week |
| T | Today |
| D / 3 / X / W | Day / 3 days / work week / week |
| Delete or Backspace | Remove the selected session (with undo) |
| Esc | Deselect |
| ⌘N | New task |

**Scrolling:** two-finger scrolling moves up and down through the day.

**Scrolling sideways:** swipe with two fingers, or use a horizontal scroll wheel or Shift+wheel. The calendar follows your fingers and snaps to the nearest **day** when you let go, so you can move a week view along one day at a time. A longer swipe or a flick moves several days, up to a week. The work week view moves a week at a time instead, since its days aren't consecutive.

**Zooming:** pinch on the trackpad (or with two fingers on the phone) to stretch or squish the hours. Fully squished, the whole day fits on screen; zoomed in, an hour can be about 3× its normal height. The time under your fingers stays in place.

**Jumping a whole page:** the ‹ › buttons and the arrow keys move a full week (or 3 days, or 1). **Today** brings back the normal Sunday-to-Saturday week.

### Try it without Firebase
`flutter run -d macos -t lib/demo_main.dart` runs the full app on sample data in memory, with no sign-in. Changes reset when it restarts.

## Tasks from images
Turn screenshots (an assignment list, a syllabus, an email) into tasks: **⋮ → Tasks from images…**, or the picture button above the task list.
1. Pick a project and add one or more images, then **Find tasks**.
2. Check what it found. Each task shows the name, due date, notes, and what the image says about the due date, so mistakes are easy to spot. Edit anything, and untick what you don't want. Tasks whose name is already in the project start unticked.
3. **Add tasks**. Nothing is saved before this.

**Setup (once, on the Mac):** install [Ollama](https://ollama.com/download) and open it. The first time, the app offers to download the model (`qwen3-vl:4b-instruct`, about 3 GB). Images are read by that model on your own computer and aren't sent to any outside service.

**On the phone:** it uses the model on your computer, over the same Wi-Fi. In Ollama's settings turn on **Expose Ollama to the network**, then enter the computer's address (like `192.168.1.5`) with the settings button at the top of the import screen. Ollama has no password, so only do this on a network you trust.

**Tips:** several normal screenshots work better than one very long one. A smaller, faster model is `qwen3-vl:2b-instruct` (settings button), but in testing it misread a syllabus table that the default model got right. Dates without a year get the nearest likely one, and numeric dates are read as month/day.

## Notifications
**⋮ → Notifications…** turns on reminders for that device. Each device is set separately, so the phone can remind you while the Mac stays quiet.
- **What:** calendar events (not all-day ones), work sessions, and due tasks. Timed tasks are reminded before their due time; tasks due on a day are reminded at 9 AM that day. Hidden project calendars and calendars that are turned off get no reminders.
- **When:** at the start, or 5, 10, 15, 30 or 60 minutes before.
- **Mark done (Android):** work session and due-task notifications have a **Mark done** button. It completes the task without opening the app.
- **How it works:** reminders are scheduled with the phone or Mac itself, from the data already on that device, so there's no server and no cost, and they work offline. The app reschedules them whenever something changes. On Android, the half-hourly background refresh (the same one that updates the widget) does too, so a session added on the Mac still gets a reminder on the phone without opening the app. On the Mac, reminders are updated while the app is running; ones already scheduled still appear after you quit.
- **Android permissions:** Android asks once to allow notifications. Reminders use exact alarms so they arrive on time (allowed for calendar apps without asking). If they don't appear, check Settings → Apps → Taskflow → Notifications, and battery restrictions.

## Google Calendar
Connect one or more Google accounts to see their calendars without iCal links, and to change them from Taskflow:
- **Connecting:** under **Calendars…** → **Google Calendar** → **Connect**, then tick which calendars to show. Your choices sync between devices; you connect each account once on each device.
- **Several accounts:** **Add another Google account** connects another one, e.g. a school account next to your personal one. Every account's calendars show together, and the sidebar lists them by account. A calendar shared with two of your accounts shows once. **Remove** next to an account disconnects only that account.
- **New blocks:** a block drawn on empty space (or long-pressed on the phone) can be **a task in a project** or **an event in one of your Google calendars**, from any connected account. Pick it in the dialog's **Add to** field; with more than one account, each calendar is labeled with its account. The dialog remembers your last choice.
- **Editing:** you can drag, resize and delete events in Google calendars you're allowed to edit (right-click → Delete, or select and press Delete). Changes go straight to Google, through the account the event came from, and are undone if Google refuses them. View-only calendars, like holidays, stay fixed.
- **Full event details:** **More options** in the new-block dialog, or **Edit** on an event (in its details, or right-click → **Edit event…**), opens the full editor: title, calendar, all day, start and end, **repeat**, location and description. Repeat offers Google's presets (daily, weekly on that day, every weekday, monthly, annually) and **Custom…** (every N days/weeks/months/years, chosen weekdays, ending never, on a date, or after N times). A repeat rule the editor can't express, like "last Friday of the month", is kept as it is.
- **Repeating events:** editing or deleting one asks, like Google Calendar, whether it's for **this event**, **this and following events**, or **all events**. "This and following" ends the series before that occurrence and, when editing, starts a new series from it. Changing the repeat rule itself can't apply to a single occurrence. Dragging an occurrence moves just that one.
- **Invitations:** events you've been invited to but haven't answered are drawn outlined, as in Google Calendar. Reply with **Going? Yes / Maybe / No** in the event's details, or right-click it. The ✉ button in the planner's toolbar (with a count) and a banner at the top of Today and Upcoming list every invitation waiting for a reply, a few weeks ahead. For a repeating event, you choose whether the reply is for that occurrence or all of them. The organizer is told your reply. Declined events are hidden. You can't move an invitation's time unless the organizer lets guests change the event.
- **Messages at the bottom** (like "Deleted …  Undo") disappear after a few seconds, or right away with ✕.
- **Updates:** changes made in Google Calendar itself appear within about 5 minutes while the app is open.
- **No duplicates:** an iCal link to a calendar you've connected through Google is hidden, so nothing shows twice. You can delete the link.
- **Home screen widget:** includes Google events. Its background refresh uses the events the app last loaded, since it can't sign in to Google on its own.

### Google Calendar setup (one time)
Google needs to know the app before it can sign in. Use the Google Cloud project that Firebase created for you; it has the same name.

1. **Turn on the API.** Open [console.cloud.google.com](https://console.cloud.google.com) and select the project. Go to **APIs & Services → Library**, search for **Google Calendar API**, and click **Enable**.
2. **Set up the consent screen.** Go to **Google Auth Platform** (or **OAuth consent screen**) and choose **External**. Fill in an app name and your email.
   - Under **Data access**, add the scope `.../auth/calendar`.
   - Under **Audience**, add your Gmail address as a test user.
   - While the app is in **Testing**, Google signs you out every 7 days. Click **Publish app** to stop that. Google will show an "unverified app" warning when you sign in; that's expected for a personal app, so continue past it.
3. **Create the client IDs.** Under **Clients** (or **Credentials → Create credentials → OAuth client ID**):
   - **Web application:** if Firebase Authentication → Sign-in method → **Google** is enabled, this already exists ("Web client (auto created by Google Service)"). Put its client ID in `googleWebClientId` in `lib/google/google_setup.dart`. Android uses it.
   - **Android:** package name `com.rzghosh.taskflow`, plus the SHA-1 fingerprint of your signing key. Get it with:
     ```sh
     keytool -list -v -keystore ~/.android/debug.keystore -alias androiddebugkey -storepass android -keypass android
     ```
     Flutter signs both debug and release builds with this key unless you set up your own. Nothing to copy into the app.
   - **Desktop app** (used by the Mac): copy its client ID and client secret into `googleDesktopClientId` and `googleDesktopClientSecret` in `lib/google/google_setup.dart`. On the Mac, **Connect** opens Google's sign-in page in your browser; when you finish, the app picks up the result and stays signed in. Nothing else to configure: Google doesn't treat a desktop app's secret as secret.
4. **Rebuild** the app on each device and connect from **Calendars…**.

The permission the Mac app needs to receive the browser sign-in (a local port) is already in `macos/Runner/*.entitlements`.

## Adding calendars
Menu (⋮) → **Calendars…** → **Add calendar**, then paste the calendar's iCal link. The screen explains where to find the link for Google, iCloud, Outlook and school portals. Calendar subscriptions sync through Firestore, so you add each one once and it appears on both devices.

How it works:
- Each device downloads the feeds itself: on launch, every 30 minutes, and when you pull down to refresh or tap refresh on the Calendars screen.
- The last download is cached on disk, so events still show offline.
- Feed downloads don't touch Firestore, so they don't count against its free quota.
- Recurring events are expanded in the calendar's own time zone, so a 10:00 class stays at 10:00 after daylight-saving changes. Cancelled occurrences and single edited occurrences are handled.
- The app only reads calendars; it never writes to them.

Known limits:
- Outlook feeds that use Windows time zone names (e.g. "Eastern Standard Time") are shown in the device's time zone.
- `WKST` is ignored, which only matters for every-N-weeks events that include Sunday.
- Google can take a few minutes to publish edits to its iCal feeds.

## Data model
Work sessions are documents at `users/{key}/sessions/{id}`: `taskId`, `start`, `end`, plus copies of the task's `title` and `project`. These copies let the calendar draw sessions of completed tasks, and they're updated when the task is renamed. Deleting a task deletes its sessions.

Projects, with their calendar colors and visibility, are stored in `users/{key}/settings/projects`. Projects that only existed as names on tasks (from older versions) are saved there the first time the app starts.

Calendar subscriptions are stored in `users/{key}/settings/calendars`, as a `feeds` list of `{id, name, url, color, enabled}`.

Each task is a document at `users/{key}/tasks/{taskId}` with these fields: `title`, `notes`, `project`, `due` (timestamp), `hasTime`, `done`, `completedAt` (present only while done), `createdAt`, `updatedAt`.

Both queries (`done == false`, and `orderBy completedAt`) use Firestore's automatic single-field indexes, so there are no indexes to create. A few hundred tasks stay far inside the free tier's 50k reads per day.

## Code layout
```
lib/
  main.dart                  Firebase init + sync key setup
  data/sync_key.dart         The sync key: saved per device, rules to publish
  models/task.dart           Task model and Firestore (de)serialization
  data/task_repository.dart  Firestore queries and writes
  calendar/ics.dart          iCal parser (unit-tested)
  calendar/calendar_event.dart  Recurrence expansion → occurrences (unit-tested)
  calendar/calendar_feeds.dart  Feed model + Firestore storage
  calendar/calendar_controller.dart  Download, cache and refresh feeds
  data/planner_store.dart    App state: tasks, sessions, project calendars
  data/firestore_planner_store.dart  …backed by Firestore (one listener each)
  data/memory_planner_store.dart     …in memory (tests, demo)
  logic/calendar_layout.dart Overlap columns, snapping, session summaries (unit-tested)
  logic/task_views.dart      Pure grouping/sorting for each tab (unit-tested)
  widgets/week_calendar.dart Time grid with drag/resize/create/drop (widget-tested)
  widgets/task_panel.dart    Planner sidebar: draggable tasks + calendar list
  screens/calendar_page.dart The planner screen
  demo_main.dart             Sample-data entry point
  import/image_reader.dart   Reads tasks from images with a local model (Ollama)
  import/due_text.dart       Turns "Jan 16 at 11:59pm" into a date (unit-tested)
  google/google_setup.dart   OAuth client IDs (fill in once)
  google/google_connection.dart  Google sign-in per device (Android: Google's sign-in; Mac: browser)
  google/google_calendars.dart   Google calendars: loading, create/move/delete (tested with a fake)
  google/google_calendar_client.dart  The Google Calendar API calls
  home_widget/agenda.dart    Rows for the Android home screen widget (unit-tested)
  home_widget/background.dart  30-minute background refresh of the widget (and reminders)
  logic/time_blocking.dart   Estimates vs. blocked time, and Find time (unit-tested)
  notifications/reminders.dart  Which reminders to schedule (unit-tested)
  notifications/notifier.dart   Schedules them with the system; Mark done
android/app/src/main/kotlin/…/AgendaWidget*.kt  The native widget that draws those rows
  screens/                   Sync key setup and home (nav rail on Mac, bottom bar on phone)
  widgets/                   Task row, the add/edit sheet, and the event editor
  calendar/event_draft.dart  Repeat rules and splitting a series (unit-tested)
test/
```
Run the tests with `TZ=America/New_York flutter test`. Running them in a daylight-saving time zone exercises the DST handling.

## Next ideas
- Recurring tasks
