"use strict";

const state = {
  catalog: null,
  projects: [],
  project: null,
  draft: { skills: [], bundles: [] },
  preview: null,
  previewGeneration: 0,
  previewPending: false,
  projectRequest: 0,
  collapsedGroups: new Set(),
};

const elements = {
  refreshButton: document.querySelector("#refresh-button"),
  lastRefresh: document.querySelector("#last-refresh"),
  status: document.querySelector("#status"),
  projectSelect: document.querySelector("#project-select"),
  draftSummary: document.querySelector("#draft-summary"),
  profileCount: document.querySelector("#profile-count"),
  profileGroups: document.querySelector("#profile-groups"),
  diagnostics: document.querySelector("#diagnostics"),
  diagnosticCount: document.querySelector("#diagnostic-count"),
  search: document.querySelector("#catalog-search"),
  catalogSummary: document.querySelector("#catalog-summary"),
  catalogSources: document.querySelector("#catalog-sources"),
  previewButton: document.querySelector("#preview-button"),
  applyButton: document.querySelector("#apply-button"),
  previewState: document.querySelector("#preview-state"),
  previewSummary: document.querySelector("#preview-summary"),
  previewErrors: document.querySelector("#preview-errors"),
  previewResults: document.querySelector("#preview-results"),
  yamlBefore: document.querySelector("#yaml-before"),
  yamlAfter: document.querySelector("#yaml-after"),
  actionCount: document.querySelector("#action-count"),
  previewActions: document.querySelector("#preview-actions"),
  warningCount: document.querySelector("#warning-count"),
  previewWarnings: document.querySelector("#preview-warnings"),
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

async function postJson(path, body) {
  const response = await fetch(path, {
    method: "POST",
    headers: { Accept: "application/json", "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
  let payload;
  try {
    payload = await response.json();
  } catch (_error) {
    payload = null;
  }
  if (!response.ok) {
    const error = new Error(payload && payload.error && payload.error.message ||
      `Request failed with status ${response.status}`);
    error.details = payload && payload.error;
    throw error;
  }
  return payload;
}

function identityKey(item) {
  return `${item.source}\u0000${item.name}`;
}

function controlKey(context, item) {
  return `${context}\u0001${identityKey(item)}`;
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
  invalidatePreview("Project changed. Preview the current draft before applying.");
  if (!projectId) {
    state.project = null;
    state.draft = copyDraft(null);
    renderSelections();
    renderDiagnostics();
    return;
  }

  if (announce) setStatus(`Loading project ${projectId}…`);
  try {
    const project = await getJson(`/api/v1/projects/${encodeURIComponent(projectId)}`);
    if (requestId !== state.projectRequest) return;
    state.project = project;
    state.draft = copyDraft(project.selections);
    renderSelections();
    renderDiagnostics();
    if (announce) setStatus(`Loaded ${project.id}. Saved selections are in a browser-only draft.`, "success");
  } catch (error) {
    if (requestId !== state.projectRequest) return;
    state.project = null;
    state.draft = copyDraft(null);
    renderSelections();
    renderDiagnostics();
    setStatus(`Could not load project ${projectId}: ${error.message}`, "error");
    if (!announce) throw error;
  }
}

async function refresh() {
  const selectedId = state.project && state.project.id;
  invalidatePreview("Catalog refresh started. Preview again after refresh completes.");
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
    renderSelections();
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
  elements.draftSummary.replaceChildren();
  if (!state.project) {
    elements.draftSummary.textContent = "No browser draft loaded.";
    return;
  }
  const skillCount = state.draft.skills.length;
  const bundleCount = state.draft.bundles.length;
  const blocked = state.project.apply_blocked ? " Project diagnostics currently block Apply." : "";
  elements.draftSummary.append(node("p", "muted",
    `Browser-only draft: ${skillCount} skill${skillCount === 1 ? "" : "s"} and ` +
    `${bundleCount} bundle${bundleCount === 1 ? "" : "s"}.${blocked}`));

  const selections = [
    ...state.draft.skills.map((item) => ({ ...item, kind: "skill" })),
    ...state.draft.bundles.map((item) => ({ ...item, kind: "bundle" })),
  ];
  if (selections.length === 0) {
    elements.draftSummary.append(node("p", "empty-state", "No items selected."));
    return;
  }

  const catalogIndex = new Map(catalogItems().map((item) => [identityKey(item), item]));
  const heading = node("h3", "summary-heading", "Selected items");
  heading.tabIndex = -1;
  heading.dataset.focusKey = "selection-summary";
  elements.draftSummary.append(heading);
  const list = node("ul", "selection-summary-list");
  selections.forEach((selection) => {
    const item = node("li", "selection-summary-item");
    const catalogItem = catalogIndex.get(identityKey(selection));
    const missing = selection.missing || !catalogItem;
    const unavailable = catalogItem && !catalogItem.enabled;
    const description = node("span", "selection-summary-name");
    description.append(node("strong", null, selection.name));
    description.append(node("span", "selection-meta", `${selection.source} · ${selection.kind}`));
    item.append(description);
    if (missing || unavailable) {
      item.append(node("span", missing ? "badge missing" : "badge unavailable-badge", missing ? "Missing" : "Unavailable"));
      const remove = node("button", "small-button", "Clear");
      remove.type = "button";
      remove.dataset.focusKey = `summary-clear\u0001${identityKey(selection)}`;
      remove.setAttribute("aria-label", `Clear ${selection.name} from the browser draft`);
      remove.addEventListener("click", () => {
        setSelected(selection.kind, selection, false);
        renderSelections("selection-summary");
      });
      item.append(remove);
    }
    list.append(item);
  });
  elements.draftSummary.append(list);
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

function selectedKeys(kind) {
  return new Set(state.draft[kind === "skill" ? "skills" : "bundles"].map(identityKey));
}

function isSelected(kind, item) {
  return selectedKeys(kind).has(identityKey(item));
}

function setSelected(kind, item, selected) {
  invalidatePreview("Draft changed. Preview again before applying.");
  const property = kind === "skill" ? "skills" : "bundles";
  const key = identityKey(item);
  const remaining = state.draft[property].filter((selection) => identityKey(selection) !== key);
  state.draft[property] = selected ? [...remaining, { source: item.source, name: item.name }] : remaining;
  state.draft[property].sort((left, right) => identityKey(left).localeCompare(identityKey(right)));
}

function setManySelected(items, selected) {
  items.forEach((item) => setSelected(item.kind, item, selected));
}

function restoreFocus(focusKey) {
  if (focusKey) {
    const match = [...document.querySelectorAll("[data-focus-key]")]
      .find((element) => element.dataset.focusKey === focusKey);
    if (match) {
      match.focus();
      return;
    }
  }
}

function renderSelections(focusKey = null) {
  renderProject();
  renderProfiles();
  renderCatalog();
  renderPreviewControls();
  restoreFocus(focusKey);
}

function renderPreviewControls() {
  elements.previewButton.disabled = !state.project || !state.catalog || state.previewPending;
  elements.previewButton.textContent = state.previewPending ? "Previewing…" : "Preview changes";
  elements.applyButton.disabled = !state.preview;
}

function invalidatePreview(message) {
  state.previewGeneration += 1;
  state.preview = null;
  state.previewPending = false;
  elements.previewState.textContent = "Not current";
  elements.previewState.className = "badge stale";
  elements.previewSummary.textContent = message;
  elements.previewErrors.replaceChildren();
  elements.previewResults.hidden = true;
  renderPreviewControls();
}

function isInstalled(item) {
  if (!state.project) return false;
  return state.project.installed.some((installed) =>
    installed.kind === item.kind && identityKey(installed) === identityKey(item));
}

function renderPreviewError(error) {
  elements.previewErrors.replaceChildren();
  const details = error.details || {};
  const wrapper = node("div", "preview-error");
  wrapper.setAttribute("role", "alert");
  wrapper.append(node("strong", null, details.code ? `Preview failed: ${details.code}` : "Preview failed"));
  wrapper.append(node("p", null, error.message));
  if (details.input) {
    wrapper.append(node("p", "diagnostic-meta", `Changed input: ${details.input}. Refresh and preview again.`));
  }
  const diagnostics = Array.isArray(details.diagnostics) ? details.diagnostics : [];
  if (diagnostics.length > 0) {
    const list = node("ul", "diagnostic-list compact");
    diagnostics.forEach((diagnostic) => {
      const item = node("li", "diagnostic");
      item.dataset.severity = diagnostic.severity || "error";
      item.append(node("strong", null, diagnostic.code));
      item.append(node("p", null, diagnostic.message));
      if (diagnostic.path) item.append(node("p", "diagnostic-meta", diagnostic.path));
      list.append(item);
    });
    wrapper.append(list);
  }
  elements.previewErrors.append(wrapper);
}

function renderPreviewAction(action, index) {
  const item = node("li", "preview-action");
  item.dataset.action = action.action;
  const heading = node("div", "preview-action-heading");
  const title = node("span", "preview-action-title");
  title.append(node("strong", null, `${index + 1}. ${action.name}`));
  title.append(node("span", "selection-meta", `${action.source} · ${action.kind}`));
  heading.append(title);
  heading.append(node("span", `badge action-${action.action}`, action.action));
  heading.append(node("span", isInstalled(action) ? "badge installed" : "badge", isInstalled(action) ? "Installed" : "Not installed"));
  item.append(heading);

  const details = node("dl", "action-details");
  [
    ["Destination", action.destination],
    ["Reason", action.reason],
    ["Lock change", action.lock_change],
    ["Source digest", action.source_digest],
    ["Destination digest", action.destination_digest],
  ].forEach(([label, value]) => {
    details.append(node("dt", null, label));
    details.append(node("dd", null, value === null ? "None" : value));
  });
  item.append(details);
  return item;
}

function renderPreview(preview) {
  elements.previewErrors.replaceChildren();
  elements.previewResults.hidden = false;
  elements.previewState.textContent = "Current";
  elements.previewState.className = "badge current";
  elements.previewSummary.textContent =
    `Preview is current for ${state.project.id}. Apply is available until the project, draft, or catalog changes.`;
  elements.yamlBefore.textContent = preview.yaml_diff.before_yaml;
  elements.yamlAfter.textContent = preview.yaml_diff.after_yaml;

  elements.actionCount.textContent = String(preview.actions.length);
  elements.previewActions.replaceChildren();
  preview.actions.forEach((action, index) => elements.previewActions.append(renderPreviewAction(action, index)));
  if (preview.actions.length === 0) {
    elements.previewActions.append(node("li", "empty-state", "No filesystem actions are required."));
  }

  elements.warningCount.textContent = String(preview.warnings.length);
  elements.previewWarnings.replaceChildren();
  if (preview.warnings.length === 0) {
    elements.previewWarnings.append(node("p", "empty-state", "No preview warnings."));
  } else {
    const list = node("ul", "warning-list");
    preview.warnings.forEach((warning) => {
      const item = node("li", "preview-warning");
      item.append(node("strong", null, warning.code));
      item.append(node("p", null, warning.message));
      item.append(node("p", "diagnostic-meta", [warning.source, warning.name].filter(Boolean).join(" · ")));
      list.append(item);
    });
    elements.previewWarnings.append(list);
  }
}

async function previewDraft() {
  if (!state.project || !state.catalog || state.previewPending) return;
  invalidatePreview("Validating the complete browser draft…");
  const generation = state.previewGeneration;
  state.previewPending = true;
  renderPreviewControls();
  setStatus(`Previewing changes for ${state.project.id}…`);
  const projectId = state.project.id;
  const request = {
    draft: { version: 1, ...copyDraft(state.draft) },
    catalog_revision: state.catalog.revision,
    project_revision: state.project.revision,
  };

  try {
    const preview = await postJson(`/api/v1/projects/${encodeURIComponent(projectId)}/preview`, request);
    if (generation !== state.previewGeneration) return;
    state.preview = preview;
    renderPreview(preview);
    setStatus(`Preview ready for ${projectId}. No project files were written.`, "success");
  } catch (error) {
    if (generation !== state.previewGeneration) return;
    state.preview = null;
    elements.previewState.textContent = "Invalid";
    elements.previewState.className = "badge invalid";
    elements.previewSummary.textContent = "Preview could not produce an applicable plan.";
    elements.previewResults.hidden = true;
    renderPreviewError(error);
    setStatus(`Preview failed for ${projectId}: ${error.message}`, "error");
  } finally {
    if (generation === state.previewGeneration) {
      state.previewPending = false;
      renderPreviewControls();
    }
  }
}

function selectionCheckbox(item, context, labelText, informational = false) {
  const wrapper = node("label", informational ? "selection-control informational" : "selection-control");
  const input = node("input");
  input.type = "checkbox";
  input.checked = isSelected(item.kind, item);
  input.disabled = informational || !state.project || !item.enabled;
  input.dataset.focusKey = controlKey(context, item);
  input.addEventListener("change", () => {
    setSelected(item.kind, item, input.checked);
    renderSelections(input.dataset.focusKey);
  });
  wrapper.append(input, node("span", null, labelText));
  return wrapper;
}

function groupItems(group) {
  const catalogIndex = new Map(catalogItems().map((item) => [identityKey(item), item]));
  const identities = group.bundle
    ? [{ ...group.bundle, kind: "bundle" }]
    : group.items.map((item) => ({ ...item, kind: "skill" }));
  return identities.map((item) => catalogIndex.get(identityKey(item)) || { ...item, enabled: false });
}

function renderProfiles() {
  elements.profileGroups.replaceChildren();
  const groups = state.catalog ? state.catalog.groups : [];
  elements.profileCount.textContent = String(groups.length);
  if (!state.catalog) {
    elements.profileGroups.append(node("p", "empty-state", "Profiles load with the catalog."));
    return;
  }
  if (groups.length === 0) {
    elements.profileGroups.append(node("p", "empty-state", "No profiles are available."));
    return;
  }

  groups.forEach((group, index) => {
    const details = node("details", "profile-card");
    details.open = !state.collapsedGroups.has(group.name);
    details.addEventListener("toggle", () => {
      if (details.open) state.collapsedGroups.delete(group.name);
      else state.collapsedGroups.add(group.name);
    });
    const summary = node("summary", "profile-summary");
    const title = node("span", "profile-title");
    title.append(node("strong", null, group.name));
    title.append(node("span", "selection-meta", group.bundle ? "Complete bundle" : `${group.items.length} skills`));
    summary.append(title);
    details.append(summary);

    const body = node("div", "profile-body");
    const items = groupItems(group);
    const selectedCount = items.filter((item) => isSelected(item.kind, item)).length;
    const groupControl = node("label", "selection-control group-control");
    const input = node("input");
    input.type = "checkbox";
    input.checked = items.length > 0 && selectedCount === items.length;
    input.indeterminate = selectedCount > 0 && selectedCount < items.length;
    input.disabled = !state.project || !group.enabled || items.length === 0 || items.some((item) => !item.enabled);
    input.dataset.focusKey = `group\u0001${group.name}`;
    const descriptionId = `profile-description-${index}`;
    input.setAttribute("aria-describedby", descriptionId);
    input.addEventListener("change", () => {
      setManySelected(items, input.checked);
      renderSelections(input.dataset.focusKey);
    });
    groupControl.append(input, node("span", null, `Select all in ${group.name}`));
    body.append(groupControl);
    body.append(node("p", "profile-description muted", group.bundle
      ? "This profile is installed only as one complete bundle."
      : "Changing this profile updates the same selections shown in every profile and source view."));
    body.lastElementChild.id = descriptionId;

    const list = node("ul", "profile-item-list");
    if (group.bundle) {
      group.nested_names.forEach((name) => {
        const child = node("li", "profile-item");
        const informational = { ...items[0], name, kind: "bundle" };
        const label = selectionCheckbox(informational, `profile-child-${group.name}`, name, true);
        label.querySelector("input").checked = items.length > 0 && isSelected("bundle", items[0]);
        child.append(label);
        list.append(child);
      });
    } else {
      items.forEach((item) => {
        const child = node("li", "profile-item");
        child.append(selectionCheckbox(item, `profile-${group.name}`, item.name));
        if (!item.enabled) child.append(node("span", "unavailable inline-status", "Unavailable"));
        list.append(child);
      });
    }
    body.append(list);
    if (!group.enabled) body.append(node("p", "unavailable", "This profile is unavailable because of catalog diagnostics."));
    details.append(body);
    elements.profileGroups.append(details);
  });
}

function matchesSearch(item, query) {
  const text = [item.source, item.name, item.description, item.kind].filter(Boolean).join(" ").toLocaleLowerCase();
  return text.includes(query);
}

function renderCatalogItem(item) {
  const card = node("article", "skill-card");
  const selected = isSelected(item.kind, item);
  card.dataset.selected = String(selected);
  card.dataset.enabled = String(item.enabled);

  const heading = node("div", "skill-heading");
  const title = node("h4");
  title.append(selectionCheckbox(item, `source-${item.source}`, item.name));
  heading.append(title);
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
      sourceItems.forEach((item) => grid.append(renderCatalogItem(item)));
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
elements.previewButton.addEventListener("click", previewDraft);

refresh();
