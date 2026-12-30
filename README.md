# Automatio for Quarto

Put a researched answer, web search results or a picture of a web page into a [Quarto](https://quarto.org) document, with [Automatio](https://automatio.ai), an AI agent for automation, coding and research.

![A document rendered with the extension](docs/example.png)

[The rendered page](https://automatio-co.github.io/automatio-quarto/) and [its source](example.qmd).

## Install

```bash
quarto add automatio-co/automatio-quarto
```

Make an API key at https://automatio.ai/integrations?tab=api-keys and set it before you render:

```bash
export AUTOMATIO_API_KEY=your-key
```

In a Quarto project you can write it in the file `_environment.local` instead. Keep that file out of Git.

The extension needs `curl`. Windows 10 and later, macOS and almost every Linux have it.

## Use

```markdown
{{< automatio ask "Which are the three newest stable releases of Quarto? A short table." >}}

{{< automatio search "Quarto extensions gallery" limit=3 >}}

{{< automatio screenshot https://quarto.org width=1280 height=720 caption="The Quarto home page" >}}
```

| Word | What it puts in the document | Options |
|---|---|---|
| `ask` | An answer from an AI agent that searches the web and reads pages | `model`, `note=false` leaves out the line that says an AI agent wrote it |
| `search` | A list of pages with a short text each | `limit` (5), `country`, `language` (two letters) |
| `screenshot` | A picture of a web page | `width`, `height`, `device` (`desktop`, `tablet`, `mobile`), `full-page=true`, `dark=true`, `caption`, `alt` |

For a question that has double quotes in it, use single quotes around it.

## Each question is asked once

Results are saved in the folder `automatio-results` next to the document. The next render reads them from there: it costs nothing, needs no key and gives the same page. Commit the folder, and your collaborators and your CI can render without a key.

- Ask one question again: delete its file, or change the question.
- Ask everything again: `AUTOMATIO_REFRESH=1 quarto render`.
- An agent can work for minutes. After 10 minutes the render goes on without the answer, and the next render picks the same task up. `AUTOMATIO_WAIT_SECONDS` changes the time.

When something goes wrong, the document shows a line that starts with `?automatio:` and the reason.

An AI agent can be wrong. Read an answer before you publish it.

## Cost and data

Free to start: 1,000 credits, no card. A search or a page costs 1 credit, a screenshot 2; a question costs what the agent uses. Prices: https://automatio.ai/pricing

The extension sends your question, search words or address with your key to automatio.ai, and nothing else from your document. Privacy: https://automatio.ai/privacy

## Tests

`python3 tests/run.py` renders a small website with the Quarto on your computer against a stand-in API. GitHub Actions does the same on Linux, macOS and Windows.

MIT licence. Questions: support@automatio.ai
