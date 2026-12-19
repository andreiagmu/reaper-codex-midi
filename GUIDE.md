# User guide

Open **Actions → Show action list** in the main window or MIDI editor. Search for **Codex MIDI** and run **Codex MIDI - Generate new take**. Use **Dock** to keep it in a REAPER docker. A keyboard shortcut is optional. Select this action and choose **Add** under shortcuts.

## Python detection

On first use the overlay checks Windows PATH, installations listed by the Windows Python launcher and common Python folders under LocalAppData, Program Files and the system drive. It prefers Python 3.10 or newer with NumPy visible in isolated mode. A Python installation without NumPy can still run MIDI generation without reference audio. Recording, analysis and reference chat need NumPy.

Both workers share the selected interpreter until you close the overlay. If you installed Python or changed PATH while REAPER was open, restart REAPER. If needed, set the Windows user environment variable `CODEX_MIDI_PYTHON` to the full path of your preferred `python.exe` without surrounding quotes, then restart REAPER. You can point it to a virtual environment. This setting overrides automatic detection.

To check a particular environment in PowerShell, replace the example path with your own.

```powershell
& 'C:\My Python\python.exe' -I -c "import numpy; print(numpy.__version__)"
```

## Model and reasoning

The main panel and **Analyze reference → Codex** share the same **Model** and **Reasoning** selectors. Each project starts with **GPT-6.3 Astra** and **High** until you save another preference. Changing either setting affects future generation, analysis and chat requests. It does not rerun an analysis, alter a running request or change your Codex desktop preferences. Local analysis uses neither setting.

On opening, the panel asks the Codex CLI for the active plan and visible models. This check may connect to Codex but sends no music or prompt. Reopen after switching accounts. If discovery fails, check your CLI version and sign-in, then click **Retry Codex model check**. Local analysis still works.

The picker combines model support with [published plan limits](https://help.openai.com/en/articles/20001354-choosing-a-model-in-chatgpt). Free, Go and Plus stop at Max. Pro and managed accounts can show Ultra when listed. Workspace permissions and usage limits may further restrict access. Unrecognized plans use levels up to High. Persistent is omitted because requests time out after 220 seconds.

The panel keeps supported project preferences. For new projects or a missing saved model, the panel prefers GPT-6.3 Astra. Otherwise it looks for Astra, Sol, Terra, then Luna, choosing the newest numeric version in the first available family. This is a preference for complex musical tasks, not a benchmark. If no family matches, it uses the first model Codex lists. For new projects and unavailable reasoning settings, it tries High, Medium, Low, Minimal and None in that order. If only higher levels exist, it picks the lowest of those. The worker checks again before sending each request and rejects unavailable combinations. This local check cannot grant access or guarantee that Codex will accept a request.

## First variation

1. Select one MIDI item. For a melody, double-click it and highlight the notes in the piano roll.
2. Check the track, scope, note count and little piano roll in the panel.
3. Describe the desired change, then choose **Generate new take**. For example, “Keep the rhythm, first note and last note. Make the middle sound like a wistful RPG town theme.”
4. Keep the source take and selection unchanged while Codex works. Playback is fine. Cancel discards the result.
5. The new take becomes active. Switch between **A Original** and **B Variation** while listening. A is the source of the latest request. B is its new take. Use REAPER's normal take controls to revisit older variations.
6. To ask for a different version of the same original, choose **A** before generating again. To refine the result, leave **B** active. Save your project normally to keep your takes.

## Returning to a project

The overlay automatically saves your prompt, selection mode, nearby MIDI checkbox, reference list, active reference, and each clip's enabled state, influence, mode, range, waveform zoom and preview volume. Reopen the overlay or return to a project tab to recover them. If both takes still exist, it can also restore the latest A/B comparison. REAPER controls the actual MIDI selection and active take. Restoring settings never starts playback, a loop or a generation.

Drafts are local to this computer in the **project-state** folder beside the scripts. They include the prompt text and reference file paths, so keep this folder private. The project file stays unchanged. Saved projects use their full path. Untitled projects have separate drafts while open. Using **Save As** with the overlay open carries the draft to the new path. Moving or renaming a project outside REAPER can leave the draft at the old path.

## Record a reference

Choose **Record...** below the prompt. Opening the recorder does not start capture. No project recording, track arming, track routing or MIDI selection is needed.

- **Audio** → choose a Windows input → **Record audio**. Wait for the red **REC** timer and watch the input meter. Hum, sing or play into your microphone. Use headphones to avoid picking up the project. This mode records mono audio without live monitoring. If the device is busy, try a different Windows input. Reopen **Record...** to refresh the list.
- **MIDI** → **Record MIDI**. Play any MIDI input enabled for notes in REAPER. For computer keys or the mouse, choose **Toggle virtual MIDI keyboard** and play in that window. Check the note counter. The recorder reads live input, including chords, velocity and sustain pedal. It does not record existing items playing on the timeline, pitch bend or plug-in audio. Hearing an instrument live depends on your existing monitoring setup.
- Click **Stop & add** to attach the performance as a new reference. At 60 seconds it attaches automatically. **Discard**, closing the panel or switching project tabs cancels unfinished recording. The recorder never starts automatically when you reopen a project.
- Drag the waveform to trim, then choose **Preview reference**. MIDI previews use a built-in synth. **Played notes** reads the actual pitches, timing and velocities from the selected range, including overlapping notes. It sends up to 160 notes when generating. MIDI lead-in is removed. Audio starts in **Melody / hum** mode. Choose **Mix / style** to analyze the sound of either preview instead.
- Recordings are WAV files in **Codex MIDI/Recordings** beside these scripts. MIDI recordings embed note data in the WAV. Keep the original file to preserve those notes. **Remove** detaches the reference and leaves its file on disk. Reference settings are saved with the local project draft. Recording and preview stay local. **Generate new take** sends the included musical measurements or note data, never the recording itself.

## Using reference audio

Choose **Add reference audio...** below the prompt. You can select several files in the dialog, drop files onto the button or use **+ Add audio...**. Each project can have up to eight references. Add the same file more than once to choose different sections. WAV, MP3, FLAC, M4A, OGG, AIFF, Opus, AAC, WMA and WavPack are supported.

Choose a numbered tab to set its mode, trim it and preview it. Click the filename to replace or relink the active file. **Remove** detaches only that reference. Check the numbers in your prompt after removal, since the remaining tabs are renumbered.

- Clear **Enabled** to leave a clip out of generation. Its numbered tab, selection, preview and influence setting remain available. Re-enable it whenever you want to bring it back.
- Drag **Influence** or Ctrl+click to enter a percentage. At 0% the clip is excluded. Try 25% for a subtle cue, 50% for a balance with the source MIDI, or 100% for a primary guide. New references and older projects start enabled at 50%. These values guide the model's musical choices. They are independent and do not have to sum to 100%. **Vol** changes only what you hear during preview.
- **Generate new take** includes only enabled references above 0%. If none qualify, generation uses your prompt and MIDI alone. Reference numbers stay fixed when toggled. For example, set Ref 1 to 85%, disable Ref 2 and set Ref 3 to 25%. Try “Follow Ref 1's contour and borrow a little of Ref 3's rhythmic bounce.”

- **Mix / style** estimates the pulse, note attacks, prominent pitch classes, dynamics and balance of low, middle and high frequencies. The preview shows the excerpt length, estimated tempo and prominent pitches. The tempo can be half or double the perceived beat. Describe the mood you want in your prompt. Try “Borrow the reference's swaying rhythm and soft accents. Write a fresh melody over the existing chords for a sleepy RPG village.”
- **Melody / hum** estimates pitches and timing from a single voice or solo instrument. Record without backing music and separate repeated notes clearly. The preview shows the first few pitches. Up to 160 detected notes inform generation. Try “Follow the rise and fall of my humming. Fit it to these four bars in the current key, keeping the final note.”

Drag across the waveform in either direction to select an excerpt. The highlighted region is used for preview, local analysis and generation. Drag either handle to trim an edge. A single click places the start and keeps the current length where possible. Choose **Zoom to selection** for a closer view and **Show full file** to return to the overview. The gold line follows playback.

Drag **Start** and **Length** or Ctrl+click to type seconds. Times can be set to hundredths of a second. The default is the first 20 seconds or the entire file if shorter. Select 0.25 to 60 seconds. Longer excerpts are usually more useful for estimating tempo. The waveform is built locally in the background once per attachment. If it cannot load, use the numeric controls.

Click **Preview reference** to hear the excerpt once. The button shows elapsed time and the actual playable length. Click **Stop preview** to end it early. Changing Start or Length stops the preview, so click again to hear the new range. Drag **Vol** to change only the preview level (65% initially). The preview uses REAPER's audio outputs independently of the project, so you can hear both together. Stop project playback first to hear the reference alone. Preview works without a prompt or a MIDI selection and does not use Codex.

If the analysis looks wrong, adjust the excerpt or switch modes. You still need a prompt and a MIDI selection for generation.

The overlay rebuilds waveforms and analysis locally when you return to a project. Keep the original audio files available. A missing file or failed analysis blocks generation only for included references. Retry, relink, disable or remove the affected clip. **Generate new take** sends the included musical measurements and influence settings along with your prompt and MIDI. The audio, filenames and paths stay local. The output is MIDI, so your REAPER instruments still determine the sound.

## Analyze a reference

Select an audio file, microphone recording or recorded MIDI reference. Drag over the waveform, then click **Analyze reference**. Try a complete phrase of 8–20 seconds. The listening guide works with disabled references, without a MIDI item or a prompt. Changing the range updates the report and the excerpt used for generation. Press **Back** to return to the main panel.

- **Sound** describes a possible mood and what might contribute to it. It also covers tempo, attack density, texture, changes in loudness and the shape of a clear pitched line. Try humming the line or tapping the pulse alongside **Preview excerpt**.
- **Harmony** suggests a key and likely chords. Click a chord to hear that part of the actual file. The numbers are seconds from the start of the selected excerpt. The letters on the right are the notes in the proposed chord. Roman numerals describe the roots relative to the first key shown. Gaps indicate sections without a clear match.
- **Prompt** lets you choose directions for the musical traits you like. **Copy ideas** copies the checked sentences. **Add to prompt** appends them to your existing text and returns to the main panel. Review and edit before generating. **Copy report** copies the listening notes, including the chord timeline.

The Sound, Harmony and Prompt tabs use local signal analysis and rules for interpreting the results. It costs no Codex usage. Mood is subjective. Key, tempo, chord labels and boundaries are estimates, especially in dense mixes, detuned material or music with changing tempo. Likely shapes include major, minor and diminished triads, major and minor sevenths and dominant sevenths. Humming alone seldom determines a chord progression. A good way to check an estimate is to sing the proposed bass note while replaying the chord.

For MIDI recorded by the overlay the guide uses embedded notes for pitches and timing. Timbre and loudness describe the built-in preview synth. Reports stay in memory while the project is open. Only text you add to your prompt becomes part of the saved draft. Opening the guide never sends audio or adds the report to a generation request.

### Optional Codex interpretation

**Analyze reference → Codex** opens a separate view. Choose **Full picture**, **Mood & color**, **Harmony** or **Melody & groove** and leave the question box empty for a full report with **Ask Codex**. Each analysis or chat message you send counts toward your signed-in Codex CLI usage. The local tabs stay available while it runs. This works for a disabled reference too, independently of MIDI generation.

The installed CLI accepts image and text inputs. A local worker makes a spectrogram (a picture of frequencies over time) from the chosen excerpt and sends it with timing, pitch, intensity, possible key and chord measurements, and your chosen focus. For MIDI recordings the first 512 selected note events may also be included. The chart and measurements can reveal musical content. Codex cannot listen to the raw recording in this workflow. The worker does not attach the audio file, file name, project, composition prompt or other references.

- **Reading** explores the emotional character, phrasing, harmony and texture. Use **Copy Codex** for the full interpretation.
- **Listen** plays highlighted moments from the actual reference. Times are relative to the selected excerpt. Playback leaves the trim unchanged.
- **Use it** gives an A/B exercise and an original MIDI direction. **Add to prompt** appends the suggested wording for you to edit. It never starts generation.

Use **Change focus or ask again** to revisit a result marked with an asterisk or request another interpretation. Reports for each focus, replay markers, chats and unsent questions are saved in the local project draft. Open **Analyze reference → Codex → Saved excerpts** to restore a previous selection and its discussion. Restoring history never sends a Codex request. Close the guide with **Back** to return to your project. Leaving the guide, switching projects or trimming while Codex is working cancels the pending request. Cancellation cannot recall data already sent. Review the analysis against playback, especially for short or dense excerpts.

### Chat about a reference

Type a question under **Analyze reference → Codex** and click **Send question**. There is no need to run a full report first. For an existing report, choose **Chat** or **Ask a follow-up**. Enter inserts a line break. Only the send button submits your text. Questions can be up to 2,400 UTF-8 bytes.

For example, ask “Why does the chord at 5 seconds feel bittersweet?” Then ask “How could I create that feeling using just two voices?” Replies use the same spectrogram and measurements as the full analysis. A question includes the current focus report when available and up to the six most recent completed question-and-answer pairs that fit within 22,000 encoded bytes. Use timestamps relative to the beginning of the selected excerpt. Check interpretations against playback.

Each reference and exact start/length selection has its own conversation. Switching focus keeps the chat for that excerpt. Use **Copy answer** or **Copy chat** to keep a copy. **Clear...** lets you clear that conversation without removing the report or your composition prompt. Chats and drafts survive panel and project changes. The full transcript stays in the local project-state folder, unencrypted. Keep it private. Duplicate attachments have independent histories. Removing an attachment or replacing an available file with a different one drops that attachment’s history. Relinking a missing file preserves its history, so choose the same recording. Save untitled projects with the overlay open for recovery after restarting REAPER. Leaving the guide with **Back** keeps your chat while cancelling any pending response. Errors and cancellation leave your question available to retry.

## Scope

- **Auto** uses highlighted notes in the active MIDI editor first, then a nonempty time selection, then the item. Check the preview.
- **Notes** replaces highlighted, unmuted notes. The edit window runs from their first start to their last end. Other notes stay in the copy.
- **Time** replaces whole, unmuted notes inside the intersection of your selection and the item. Notes crossing either edge are protected.
- **Item** uses all unmuted notes in the item, ignoring the time selection.

Each request creates a separate take of the entire item and edits only the requested notes in the new take. Undo immediately after generation removes that take. Switching A/B also creates undo entries.

## Data and limits

Generation uses the signed-in Codex CLI and counts toward your Codex usage. Each request is independent. Your prompt, targeted note events, timing, meter and optional reference analysis are sent to Codex. **Include nearby MIDI for context** also sends a limited set of surrounding MIDI notes and notes from up to five other tracks. Turn it off to exclude surrounding notes. The assistant does not attach audio, project files or plug-in presets. It uses temporary files in the jobs folder and an ephemeral CLI run. Cancelling does not recall information already sent.

Use one unlocked, embedded MIDI item, up to 192 source notes and 128 quarter notes at once. For repeated source loops, make a separate glued copy first. Keep Play all takes off. No audio edits, empty-item generation or CC editing. Results outside the window, on unexpected channels, or colliding with protected notes are rejected. If a take or its selection changes during generation, check the preview before trying again.

The installed action needs the Lua files, worker.py, reference.py, listening.py, codex_guide.py and recorder.py together in this folder. The original setup used ReaImGui 0.10, Python 3.12 and Codex CLI. Reference analysis uses NumPy and FFmpeg. Playback uses preview.lua, SWS and REAPER's decoders. If a format analyzes successfully but cannot be previewed, try a WAV copy. If moved, load the main Lua script in both action lists again. Closing the panel stops it. To uninstall, remove its entries from the Main and MIDI Editor action lists.
