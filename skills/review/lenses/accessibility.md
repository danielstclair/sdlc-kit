# Lens: accessibility

Apply each item to changed markup, components and styles (WCAG 2.2 AA):

- **Semantics**: native elements for their role (`button`, `a[href]`, `label`, headings in order, lists, `table` for tabular data); no clickable `div`/`span`.
- **Names**: every interactive element and form control has an accessible name; icon-only buttons carry `aria-label`; images carry meaningful `alt` or `alt=""` when decorative.
- **Keyboard**: everything clickable is reachable and operable by keyboard; no positive `tabindex`; custom widgets handle Enter, Space, Escape and arrows per the ARIA pattern.
- **Focus**: visible focus style; focus moves into opened dialogs and menus, is trapped while modal, and returns to the trigger on close; route changes move focus or announce.
- **ARIA**: only where native semantics fall short; states (`aria-expanded`, `aria-selected`, `aria-checked`) kept in sync with the UI; no `aria-hidden` on focusable content.
- **Announcements**: async results, errors and toasts reach screen readers (`aria-live`, `role="alert"`, `role="status"`).
- **Forms**: errors tied to their field (`aria-describedby`, `aria-invalid`), required fields marked, inputs carry `type` and `autocomplete`.
- **Color and contrast**: text 4.5:1 (3:1 large), UI boundaries 3:1; meaning never carried by color alone.
- **Motion and layout**: animations respect `prefers-reduced-motion`; content reflows at 320px and 200% zoom without loss; touch targets at least 24×24px.
