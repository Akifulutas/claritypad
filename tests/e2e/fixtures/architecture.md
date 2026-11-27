# System Architecture Overview

> [!NOTE]
> All storage runs 100% client-side in the browser with zero external backend dependencies.

## 1. Request & Storage Flow

```mermaid
flowchart LR
  User[User Action] --> UI[ClarityPad UI]
  UI --> Store[LocalStorage Engine]
  UI --> Preview[Markdown & MathJax Preview]
```

## 2. Sequence Diagram

```mermaid
sequenceDiagram
  participant U as User
  participant A as App
  participant S as Storage
  U->>A: Import Markdown
  A->>S: Save clarityPadNote
  A-->>U: Render Preview
```

## 3. Data Schema & Queries

```python
def normalize_order(notes: list[dict]) -> list[dict]:
    return [dict(item, order=idx) for idx, item in enumerate(notes)]
```

```sql
SELECT folder_id, COUNT(*) AS note_count
FROM notes
GROUP BY folder_id
ORDER BY folder_id ASC;
```

## 4. Component Matrix

| Component | Responsibility | Persistence |
| :--- | :--- | :--- |
| Sidebar | Folder and note navigation | `clarityPadWorkspace` |
| Editor | Raw Markdown & LaTeX input | `clarityPadNote_<id>` |
