# Ask User

Lets the model ask you several questions in one form. You answer them one at
a time, with "Question 2 of 4" and a row of steps showing how far you are.
After the last one, a review lists every answer (or what is still missing);
change any of them from there, then send them all together. A form with a
single question has no review: enter sends it.

Version 2 replaces the one question at a time of version 1. The tool keeps
its name and its arguments, so a model that used version 1 still works.

Question types:

- `single_select`: pick one option, or type your own answer.
- `multi_select`: check several options; typed text goes along with them.
- `text_input`: type an answer, with an optional `placeholder`.
- `confirm`: yes or no.
- `number`: a number, kept between `min` and `max` when they are given.
- `date`: a date written as YYYY-MM-DD.

Any question can have a `default` (the starting answer) and can be marked
`optional`, which lets you leave it empty; it is then sent as skipped. An
option can be `recommended` (the form starts on it, unless a default says
otherwise), have a `description`, and have a Markdown `preview`, such as code,
a diff or a sketch, shown while that option is selected. When the Canvas
plugin (2.1 or later) is installed, an option can also have a `visual`: a
canvas view (a chart, a table, a drawing) drawn in place of the Markdown
preview, for display only. Without Canvas, or if the view is invalid, the
Markdown preview shows instead.

In the terminal the form takes the place of the input field, drawn in your
prompt's style. Your draft comes back when the form is answered. Previews
show beside the options when the terminal is at least 100 columns wide, and
under them otherwise. In the desktop app the form takes the place of the
input field, inside the input bar, and scrolls when it is taller than most of the
window; panels docked at the bottom, such as the todo list, step aside until
it closes, and a terminal in a window of its own stays. Where the input bar has no room inside (a phone, or a bone before
3.0.16) the form is a card just above it, as wide as it. Previews show beside
the options, or under them when the form is narrow. Click an option to choose it, a step to jump to that question,
or a row of the review to change that answer; Back, Cancel and Next (Review,
Send) are buttons. Your draft in the input bar is left alone. While this plugin is loaded, the desktop app's built-in question card
is hidden for these forms and restored when the plugin unloads. Other
questions, such as approvals, keep the built-in card.

- `↑`/`↓` move between options, `1`-`9` pick (or toggle) one directly.
- `enter` answers the question and moves to the next one; after the last it
  opens the review, and on the review it sends. If an answer is not valid,
  the form stays on it and says why; sending from the review goes back to the
  first answer that is missing.
- On the review, `1`-`9` reopen that question; answering it comes straight
  back to the review.
- `shift+tab` goes back a question, `tab` skips ahead without answering.
- `space` toggles in a multi-select; `y`/`n` answer a confirm.
- `esc` cancels the whole form.
- Enter, esc and `1`-`9` are ignored for a moment after the form appears, so
  the key that opened it does not answer it.

A form belongs to the chat that asked it. It shows only while that chat is on
screen, and is put away, with its answers kept, while you look at another
chat.

The tool returns `{ cancelled, answers }`. Each answer has `question` and
`type`, plus the fields version 1 returned (`value`, `label`, `index`,
`values`, `labels`, `custom`) or `skipped = true`.

Install with `python3 install.py ask_user` from the repository root.
