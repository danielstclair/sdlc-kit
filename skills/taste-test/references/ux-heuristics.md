# UX & Accessibility Evaluation Guide

Evaluate every audited journey against Nielsen's usability heuristics and applicable WCAG 2.2 (Level A/AA) accessibility criteria. Ground every finding in **specific user impact** and provide a **concrete improvement**. Never present personal aesthetic preferences as objective defects.

## 1. Usability Heuristics Checklist

| Principle | Key Audit Questions |
|---|---|
| **Visibility of system status** | Does the user always know what state the system is in (loading, saving, saved, error, step X of Y) within reasonable time? |
| **Match between system and user expectations** | Do terminology, mental models, units, and action outcomes match how users think—not internal database or API jargon? |
| **User control and freedom** | Are undo, redo, cancel, back, and close clearly available without losing unrelated work? |
| **Consistency and standards** | Do similar actions, labels, icons, button ordering, validation styles, and shortcuts behave identically across features? |
| **Error prevention** | Does the UI prevent foreseeable mistakes via constraints, sensible defaults, clear input hints, and confirmation on destructive actions? |
| **Recognition over recall** | Are relevant options, constraints, and previously entered values visible when needed rather than memorized from earlier screens? |
| **Efficiency of use** | Are common tasks concise without repetitive clicks, forced re-entry, or unnecessary modal round-trips? |
| **Visual hierarchy & clarity** | Is the primary action unmistakable? Is secondary/destructive intent visually distinct? Does layout scannability guide the eye? |
| **Error recognition and recovery** | Are errors stated in plain language, located near the cause, explaining why it failed and exactly how to fix it? |
| **Help and guidance** | Is contextual guidance available at moments of ambiguity (empty states, complex fields, permissions limits) without cluttering? |
| **Content clarity** | Are labels, button verbs, headings, and status messages unambiguous and truthful (e.g., "Discard changes" vs. vague "OK")? |

## 2. Accessibility & Responsive Checklist (WCAG 2.2 A/AA)

| Dimension | Verification Checks |
|---|---|
| **Keyboard navigation** | Every interactive control reachable via `Tab`/`Shift+Tab`, activatable via `Enter`/`Space`, dismissible via `Escape`; no keyboard traps (WCAG 2.1.1, 2.1.2). |
| **Focus management** | Visible focus indicator on all interactive elements (2.4.7); focus moves into opened dialogs/drawers and returns to the trigger on close; error summaries or first invalid field receive focus on failed submit. |
| **Accessible labels & semantics** | Inputs have programmatic `<label>` / `aria-label`; icon-only buttons have accessible names; landmarks and heading levels follow logical structure; error messages are linked via `aria-describedby` / `aria-invalid` and announced via live regions (1.3.1, 3.3.1, 4.1.2, 4.1.3). |
| **Color contrast & non-color cues** | Text meets ≥ 4.5:1 (3:1 large text) and UI components/focus rings meet ≥ 3:1 (1.4.3, 1.4.11); error/status states never rely on color alone (1.4.1). |
| **Responsive layouts** | Core flows remain functional at narrow mobile (~375px), tablet (~768px), and desktop viewports without horizontal scroll traps, clipped CTAs, or overlapping sticky bars (1.4.10). |
| **Touch target usability** | Interactive targets are comfortably sized and spaced (≥ 24×24 CSS px minimum per WCAG 2.5.8; target ≥ 44×44 px for mobile primary actions) so adjacent controls are not accidentally tapped. |

## 3. Evidence & Objectivity Discipline

Every UX finding (`UX-NNN`) MUST include:
1. **Heuristic or WCAG criterion violated** (recorded in `heuristics` / `wcag_criteria`).
2. **Concrete scenario** where the user encounters the issue (`affected_branch_ids`, `reproduction_steps`).
3. **Specific user impact** (e.g., "Keyboard users cannot dismiss the address modal without reloading the page" or "Canceling a new address discards 6 filled fields with zero confirmation").
4. **Concrete, minimal improvement** (e.g., "Prompt to discard when form is dirty, or keep unsaved fields until explicit Discard").

**Do NOT flag:**
- Subjective color palette, typography, or layout taste unless it harms legibility, contrast, hierarchy, or consistency.
- Speculative redesigns unrelated to an observable user struggle or heuristic violation.
- If suggesting an optional polish idea with no broken heuristic, assign severity `P4` and verification method `ux-recommendation`.
