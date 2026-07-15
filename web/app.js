"use strict";

const state = {
  catalog: null,
  projects: [],
  project: null,
  draft: { skills: [], bundles: [] },
  projectRequest: 0,
};

const elements = {
  refreshButton: document.querySelector("#refresh-button"),
  lastRefresh: document.querySelector("#last-refresh"),
  status: document.querySelector("#status"),
  projectSelect: document.querySelector("#project-select"),
  draftSummary: document.querySelector("#draft-summary"),
  diagnostics: document.querySelector("#diagnostics"),
  diagnosticCount: document.querySelector("#diagnostic-count"),
  search: document.querySelector("#catalog-search"),
  catalogSummary: document.querySelector("#catalog-summary"),
  catalogSources: document.querySelector("#catalog-sources"),
};

function node(tag, className, text) {
  const element = document.createElement(tag);
  if (className) element.className = className;
  if (text !== undefined) element.textContent = text;
  return element;
}

function setStatus(message, kind = "info") {
  elements.status.textContent = message;
  elements.status.dataset.kind = kind;
}

async function getJson(path) {
  const response = await fetch(path, { headers: { Accept: "application/json" } });
  let payload;
  try {
    payload = await response.json();
  } catch (_error) {
    payload = null;
  }
  if (!response.ok) {
    const serverMessage = payload && payload.error && payload.error.message;
    throw new Error(serverMessage || `Request failed with status ${response.status}`);
  }
  return payload;
}

function identityKey(item) {
  return `${item.source}\u0000${item.name}`;
}

function copyDraft(selections) {
  return {
    skills: selections ? selections.skills.map((item) => ({ ...item })) : [],
    bundles: selections ? selections.bundles.map((item) => ({ ...item })) : [],
  };
}

function populateProjects(selectedId) {
  elements.projectSelect.replaceChildren();
  if (state.projects.length === 0) {
    const option = node("option", null, "No projects found");
    option.value = "";
    elements.projectSelect.append(option);
    elements.projectSelect.disabled = true;
    return;
  }

  state.projects.forEach((project) => {
    const option = node("option", null, project.id);
    option.value = project.id;
    option.selected = project.id === selectedId;
    elements.projectSelect.append(option);
  });
  elements.projectSelect.disabled = false;
}

async function loadProject(projectId, announce = true) {
  const requestId = ++state.projectRequest;
  if (!projectId) {
    state.project = null;
    state.draft = copyDraft(null);
    renderProject();
    renderCatalog();
    renderDiagnostics();
    return;
  }

  if (announce) setStatus(`Loading project ${projectId}…`);
  try {
    const project = await getJson(`/api/v1/projects/${encodeURIComponent(projectId)}`);
    if (requestId !== state.projectRequest) return;
    state.project = project;
    state.draft = copyDraft(project.selections);
    renderProject();
    renderCatalog();
    renderDiagnostics();
    if (announce) setStatus(`Loaded ${project.id}. Saved selections are in a browser-only draft.`, "success");
  } catch (error) {
    if (requestId !== state.projectRequest) return;
    state.project = null;
    state.draft = copyDraft(null);
    renderProject();
    renderCatalog();
    renderDiagnostics();
    setStatus(`Could not load project ${projectId}: ${error.message}`, "error");
    if (!announce) throw error;
  }
}

async function refresh() {
  const selectedId = state.project && state.project.id;
  elements.refreshButton.disabled = true;
  setStatus("Refreshing projects and canonical catalog…");
  try {
    const [catalog, projectsPayload] = await Promise.all([
      getJson("/api/v1/catalog"),
      getJson("/api/v1/projects"),
    ]);
    state.catalog = catalog;
    state.projects = projectsPayload.projects;
    const nextId = state.projects.some((project) => project.id === selectedId)
      ? selectedId
      : state.projects[0] && state.projects[0].id;
    populateProjects(nextId);
    renderCatalog();
    renderDiagnostics();
    await loadProject(nextId, false);
    const refreshedAt = new Date();
    elements.lastRefresh.dateTime = refreshedAt.toISOString();
    elements.lastRefresh.textContent = refreshedAt.toLocaleTimeString([], {
      hour: "2-digit",
      minute: "2-digit",
      second: "2-digit",
    });
    const projectMessage = nextId ? ` Project ${nextId} is loaded.` : " No projects were found.";
    setStatus(`Refresh complete.${projectMessage}`, "success");
  } catch (error) {
    setStatus(`Refresh failed: ${error.message}`, "error");
  } finally {
    elements.refreshButton.disabled = false;
  }
}

function renderProject() {
  if (!state.project) {
    elements.draftSummary.textContent = "No browser draft loaded.";
    return;
  }
  const skillCount = state.draft.skills.length;
  const bundleCount = state.draft.bundles.length;
  const blocked = state.project.apply_blocked ? " Project diagnostics currently block Apply." : "";
  elements.draftSummary.textContent =
    `Browser draft loaded from saved state: ${skillCount} skill${skillCount === 1 ? "" : "s"} and ` +
    `${bundleCount} bundle${bundleCount === 1 ? "" : "s"}.${blocked}`;
}

function allDiagnostics() {
  if (!state.catalog) return [];
  const catalogDiagnostics = [
    ...state.catalog.diagnostics,
    ...state.catalog.skills.flatMap((item) => item.diagnostics),
    ...state.catalog.bundles.flatMap((item) => item.diagnostics),
  ].map((diagnostic) => ({ ...diagnostic, scope: "Catalog" }));
  const projectDiagnostics = state.project
    ? state.project.diagnostics.map((diagnostic) => ({ ...diagnostic, scope: `Project ${state.project.id}` }))
    : [];
  return [...catalogDiagnostics, ...projectDiagnostics];
}

function renderDiagnostics() {
  const diagnostics = allDiagnostics();
  elements.diagnosticCount.textContent = String(diagnostics.length);
  elements.diagnostics.replaceChildren();
  if (!state.catalog) {
    elements.diagnostics.append(node("p", "empty-state", "Diagnostics load with the catalog."));
    return;
  }
  if (diagnostics.length === 0) {
    elements.diagnostics.append(node("p", "empty-state", "No catalog or project diagnostics."));
    return;
  }

  const list = node("ul", "diagnostic-list");
  diagnostics.forEach((diagnostic) => {
    const item = node("li", "diagnostic");
    item.dataset.severity = diagnostic.severity || "error";
    item.append(node("strong", null, `${diagnostic.scope}: ${diagnostic.code}`));
    item.append(node("p", null, diagnostic.message));
    const details = [diagnostic.source, diagnostic.item, diagnostic.path].filter(Boolean).join(" · ");
    if (details) item.append(node("p", "diagnostic-meta", details));
    list.append(item);
  });
  elements.diagnostics.append(list);
}

function catalogItems() {
  if (!state.catalog) return [];
  return [
    ...state.catalog.skills.map((item) => ({ ...item, kind: "skill" })),
    ...state.catalog.bundles.map((item) => ({ ...item, kind: "bundle", description: "Complete source bundle" })),
  ];
}

function matchesSearch(item, query) {
  const text = [item.source, item.name, item.description, item.kind].filter(Boolean).join(" ").toLocaleLowerCase();
  return text.includes(query);
}

function renderCatalogItem(item, selectedKeys) {
  const card = node("article", "skill-card");
  const selected = selectedKeys.has(identityKey(item));
  card.dataset.selected = String(selected);
  card.dataset.enabled = String(item.enabled);

  const heading = node("div", "skill-heading");
  heading.append(node("h4", null, item.name));
  const label = selected ? "In browser draft" : item.kind;
  heading.append(node("span", selected ? "badge selected" : "badge", label));
  card.append(heading);
  card.append(node("p", "skill-description", item.description || "No description provided."));
  if (!item.enabled) card.append(node("p", "unavailable", "Unavailable because of catalog diagnostics."));
  return card;
}

function renderCatalog() {
  elements.catalogSources.replaceChildren();
  if (!state.catalog) {
    elements.catalogSummary.textContent = "Catalog not loaded.";
    return;
  }

  const query = elements.search.value.trim().toLocaleLowerCase();
  const items = catalogItems().filter((item) => matchesSearch(item, query));
  const selectedKeys = new Set([
    ...state.draft.skills.map(identityKey),
    ...state.draft.bundles.map(identityKey),
  ]);
  elements.catalogSummary.textContent = query
    ? `${items.length} matching catalog item${items.length === 1 ? "" : "s"}.`
    : `${items.length} catalog item${items.length === 1 ? "" : "s"} across ${state.catalog.sources.length} sources.`;

  const itemsBySource = new Map(state.catalog.sources.map((source) => [source, []]));
  items.forEach((item) => {
    if (!itemsBySource.has(item.source)) itemsBySource.set(item.source, []);
    itemsBySource.get(item.source).push(item);
  });

  let visibleSources = 0;
  itemsBySource.forEach((sourceItems, source) => {
    if (query && sourceItems.length === 0 && !source.toLocaleLowerCase().includes(query)) return;
    visibleSources += 1;
    const section = node("section", "source-card");
    const heading = node("div", "source-heading");
    heading.append(node("h3", null, source));
    heading.append(node("span", "count", String(sourceItems.length)));
    section.append(heading);
    if (sourceItems.length === 0) {
      section.append(node("p", "empty-state", "No matching skills or bundles in this source."));
    } else {
      const grid = node("div", "skill-grid");
      sourceItems.forEach((item) => grid.append(renderCatalogItem(item, selectedKeys)));
      section.append(grid);
    }
    elements.catalogSources.append(section);
  });

  if (visibleSources === 0) {
    elements.catalogSources.append(node("p", "empty-state", "No catalog items match this search."));
  }
}

elements.refreshButton.addEventListener("click", refresh);
elements.projectSelect.addEventListener("change", (event) => loadProject(event.target.value));
elements.search.addEventListener("input", renderCatalog);

refresh();
