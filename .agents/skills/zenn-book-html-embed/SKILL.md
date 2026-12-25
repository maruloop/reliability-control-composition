---
name: zenn-book-html-embed
description: Use when adding or replacing diagrams in a Zenn Book, especially progressive STPA control structures or resilience-control interactions that readers should step through.
---

# Zenn Book HTML Embed Mini-Slides

## Purpose

Use Zenn's `html-embed` block for a compact, reader-controlled sequence when understanding depends on changes over time, causal steps, or before-and-after states. Keep its HTML and CSS inside the book's Markdown so the source stays in the same Git repository. Zenn's own hosted embed runtime renders the block in an iframe; authors do not need to host a slide deck separately. The block runs without custom JavaScript; radio inputs, labels, and CSS `:checked` selectors can provide navigation.

## Choose the smallest useful representation

- Use Mermaid for a static dependency map or a control structure that fits in one view.
- Use a mini-slide when a reader benefits from revealing a control action, feedback, state transition, or interaction in stages.
- Keep prose, a table, or a short list when the diagram would only repeat nearby text.
- Do not turn every image placeholder into an interactive deck. A slide deck adds repeated markup and should earn that maintenance cost.

## Check current Zenn behavior

Before authoring, re-read Zenn's [HTML embed announcement](https://info.zenn.dev/2026-11-11-html-embed) and [Markdown guide](https://zenn.dev/zenn/articles/markdown-guide). The feature is Beta and may change. As of 2026-12-25, Zenn documents Book support, HTML/CSS, no JavaScript, radio/checkbox input support, a 50 KB block limit, and a 500 px display-height limit. Confirm the current allowlist and limits instead of assuming SVG, local files, forms, external assets, or a particular Zenn CLI version will work.

## Authoring rules

1. Put the complete `<style>` and markup in one fenced `html-embed` block. Do not add a separate CDN, slide host, custom JavaScript, or image file.
2. Use one radio group per deck. Give each deck's radios and IDs unique names. Set the first slide to `checked` so the initial state is useful. For the `~ .pages` selectors below, each input and `.pages` must share the same parent.
3. Keep radio inputs and their labels visible and usable by keyboard. Provide clear Previous/Next labels, a slide count, and direct slide selection. Do not use `display: none` for the controls.
4. Keep every slide within the 500 px height limit and each block below 50 KB. Prefer simple HTML boxes, text, and CSS over SVG or elaborate animation.
5. Give static diagrams English headings, node names, arrow labels, legends, and notes, following this repository's `AGENTS.md`. Use `Service A`, `Service B`, `Service C`, `Closed Circuit`, and `Open Circuit` where applicable.
6. Check dark mode, narrow screens, contrast, keyboard navigation, and the rendered height. Include a short Japanese sentence around the embed when readers need context beyond the diagram labels.
7. Start with inline authoring. Add a Markdown-to-HTML generator only after repeated decks show that the generator will remove more maintenance than it creates; verify its output against Zenn's current allowlist and size limit.

## Minimal pattern

```html-embed
<style>
.deck .page { display: none; }
#deck-one:checked ~ .pages .page-one,
#deck-two:checked ~ .pages .page-two { display: block; }
</style>
<div class="deck">
  <input id="deck-one" name="example-deck" type="radio" checked>
  <label for="deck-one">1</label>
  <input id="deck-two" name="example-deck" type="radio">
  <label for="deck-two">2</label>
  <div class="pages">
    <section class="page page-one">State one <label for="deck-two">Next →</label></section>
    <section class="page page-two"><label for="deck-one">← Previous</label> State two</section>
  </div>
</div>
```

## Verify before committing

1. Use the repository's current Zenn preview command, including the chapter being changed. Confirm the fenced block renders as an embed rather than a code sample.
2. Click Previous/Next and direct selectors; check keyboard operation and the first-slide default.
3. Check mobile-width layout, light and dark themes, block height, and byte size. A check that the iframe exists does not prove a page is visible: verify each selected state after sanitization. Record any behavior that cannot be checked in local preview as unverified; a local preview does not prove the hosted Zenn sanitizer behaves identically.
4. Re-check that the prose and existing STPA analysis agree with the states and arrows shown. Do not add an external image just to patch a rendering limitation.
