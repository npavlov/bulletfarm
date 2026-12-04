import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import { setUpDesignSystem } from "./design-system/setup";
import { App } from "./App";
import { BudgetWarnings } from "./screens/Budgets";
import { ReviewPauseBanners } from "./screens/ReviewPauseBanners";

setUpDesignSystem();

const root = document.getElementById("root");
if (!root) throw new Error("index.html has no #root element");

createRoot(root).render(
  <StrictMode>
    <BudgetWarnings />
    <ReviewPauseBanners />
    <App />
  </StrictMode>,
);
