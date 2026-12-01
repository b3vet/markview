# Math & Diagrams

## LaTeX (KaTeX)

Inline math like $E = mc^2$ or $\alpha_i \le \sqrt{x^2 + y^2}$ sits in the text.
Prices stay plain text: it costs $5 and $10, and \$escaped\$ dollars too.

Display math with `$$`:

$$
\int_{-\infty}^{\infty} e^{-x^2}\,dx = \sqrt{\pi}
$$

$$ \sum_{n=1}^{\infty} \frac{1}{n^2} = \frac{\pi^2}{6} $$

A GitHub-style `math` fence:

```math
\begin{aligned}
  \nabla \cdot \mathbf{E} &= \frac{\rho}{\varepsilon_0} \\
  \nabla \times \mathbf{B} &= \mu_0 \mathbf{J} + \mu_0 \varepsilon_0 \frac{\partial \mathbf{E}}{\partial t}
\end{aligned}
```

Code is left alone: `$not math$`.

## Mermaid

```mermaid
flowchart LR
  A[Open .md] --> B{Has math or diagrams?}
  B -- yes --> C[Load KaTeX / Mermaid]
  B -- no --> D[Render right away]
  C --> D
```

```mermaid
sequenceDiagram
  participant E as Editor
  participant P as Preview
  E->>P: render(src)
  P-->>E: scroll position
```

```mermaid
pie title Where the time goes
  "Reading" : 70
  "Writing" : 25
  "Fiddling with settings" : 5
```

A broken diagram shows an error instead:

```mermaid
flowchart LR
  A --> 
```
