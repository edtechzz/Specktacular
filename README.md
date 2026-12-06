# Specktacular

A vocabulary game for Secondary 1 students. Players start as a tiny **Speck** and grow to **Splodge, Blob, Smudge, Splatter** and finally **Lump**, a Hall of Famer.

| File | What it is |
|---|---|
| `index.html` | The whole game, in one file. |
| `supabase-setup.sql` | Creates the database in Supabase. You run it once. |
| `sw.js` | Lets the game open with no internet once it has loaded. |

The game comes with all 167 words from *2027 S1 Vocabulary* (13 sets).

## How saving works

With Supabase connected:
- **All progress is saved in your Supabase database.** Students can carry on from any device by logging in with their **name and 4-digit PIN**.
- The **word list** and **Hall of Fame** are shared by the whole class.
- If the internet drops, progress is kept on the device and uploads automatically when it's back. The chip next to the student's level shows ☁️ Saved, ⏳ Saving or 📴 Offline.
- Students can't read or change each other's data. The browser can only use the functions in `supabase-setup.sql`, which check the student's login or your teacher PIN. PINs are stored encrypted (bcrypt).

Without Supabase (the two settings left empty), the game saves in each browser only.

## Setup (about 10 minutes)

### 1. Create the database (Supabase)
1. Go to supabase.com → **New project**. Pick a region near you (e.g. Singapore) and wait for it to start.
2. Open `supabase-setup.sql`. Find the line marked `>>> CHANGE THIS <<<` and replace `change-me-2027` with your own teacher PIN (at least 6 characters).
3. In Supabase: **SQL Editor → New query**. Paste the whole file and click **Run**. It should say "Success".
4. Go to **Project Settings → API** and copy the **Project URL** and the **anon public** key.

### 2. Connect the game
Open `index.html` and fill in the two lines near the top:

```js
const SUPABASE_URL = 'https://xxxxxxxx.supabase.co';
const SUPABASE_ANON_KEY = 'eyJhbGciOi...';
```

The anon key is designed to be public, so it's fine in the page. Never paste the **service_role** key here.

### 3. Put it online (GitHub + Vercel)
1. Create a GitHub repository and upload `index.html`, `sw.js`, `supabase-setup.sql` and this README.
2. In Vercel: **Add New → Project**, import the repository and click **Deploy**. No settings are needed.
3. Give students the link. When you edit `index.html` on GitHub, Vercel updates the site automatically.

## Teacher area

Click **🍎 Teacher** on the start screen and enter your teacher PIN.

- **Students:** level, progress, words mastered and last played for every student, on any device. **Reset**, **New PIN** (if a student forgets theirs, or gets locked out after too many wrong tries), **Delete**, and **Test mode** to jump a profile to any level.
- **Word list:** edit as `word | definition | example sentence`, or load a CSV. A line starting with `#` begins a new set. Changes apply to every student. Untick sets to leave them out for now.
- **Settings:** change the teacher PIN, or clear the Hall of Fame.
- **Backup:** download a copy of all progress. Supabase also keeps its own backups.

## Good to know
- Player names must be unique across the whole game. If two students share a name, add a class or initial (e.g. "Ava 1A").
- After 8 wrong PIN tries, a student is locked out for 5 minutes. After 5 wrong teacher PIN tries, the teacher area is locked for 10 minutes.
- Free Supabase projects pause after a week with no activity. If that happens, open the Supabase dashboard and click **Restore**.
