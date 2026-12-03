// Estado en memoria de la sesión del panel.
const state = {
  teams: [],
  tournaments: [],
  selectedTournamentId: null,
  groups: [],
  matches: [],
  recentMatches: [],
};

// --- Utilidades de UI ---

function showToast(message, isError = false) {
  const toast = document.getElementById("toast");
  toast.textContent = message;
  toast.classList.toggle("error", isError);
  toast.hidden = false;
  clearTimeout(showToast._t);
  showToast._t = setTimeout(() => (toast.hidden = true), 3500);
}

function switchView(view) {
  let activeLabel = "Torneos";
  document.querySelectorAll(".nav-item").forEach((btn) => {
    const isActive = btn.dataset.view === view;
    btn.classList.toggle("is-active", isActive);
    if (isActive) {
      btn.setAttribute("aria-current", "page");
      activeLabel = btn.querySelector(".nav-label")?.textContent?.trim() || activeLabel;
    } else {
      btn.removeAttribute("aria-current");
    }
  });
  document.querySelectorAll(".view").forEach((section) => {
    section.classList.toggle("is-active", section.id === `view-${view}`);
  });
  const viewLabel = document.getElementById("current-view-label");
  if (viewLabel) viewLabel.textContent = activeLabel;
}

async function safeCall(fn, errorPrefix) {
  try {
    return await fn();
  } catch (err) {
    showToast(`${errorPrefix}: ${err.message}`, true);
    return null;
  }
}

// --- Health check ---

async function checkApiHealth() {
  const statusEl = document.getElementById("api-status");
  const label = statusEl.querySelector(".api-status-label") || statusEl;
  label.textContent = "Verificando...";
  statusEl.className = "api-status checking";
  try {
    await Api.checkHealth();
    label.textContent = "API conectada";
    statusEl.classList.remove("checking", "error");
    statusEl.classList.add("ok");
  } catch {
    label.textContent = "API sin conexión";
    statusEl.classList.remove("checking", "ok");
    statusEl.classList.add("error");
  }
}

// --- Teams ---

async function loadTeams() {
  const teams = await safeCall(() => Api.getTeams(), "No se pudieron cargar los equipos");
  state.teams = teams || [];
  renderTeamsTable();
  populateTeamSelects();
}

function renderTeamsTable() {
  const grid = document.getElementById("teams-grid");
  const empty = document.getElementById("teams-empty");
  const summary = document.getElementById("team-summary");
  grid.innerHTML = "";
  summary.textContent = `${state.teams.length} equipo${state.teams.length === 1 ? "" : "s"} registrado${state.teams.length === 1 ? "" : "s"}`;

  if (state.teams.length === 0) {
    empty.hidden = false;
    return;
  }
  empty.hidden = true;

  grid.innerHTML = state.teams.map((team, index) => `
    <article class="team-card">
      <span class="team-number">${String(index + 1).padStart(2, "0")}</span>
      <div class="team-card-body">
        <strong>${escapeHtml(team.name)}</strong>
      </div>
      <button class="btn btn-danger btn-small" data-action="delete-team" data-id="${team.id}">Eliminar</button>
    </article>
  `).join("");
}

async function handleCreateTeam(e) {
  e.preventDefault();
  const nameInput = document.getElementById("team-name");
  const name = nameInput.value.trim();
  if (!name) return;

  const created = await safeCall(() => Api.createTeam({ name }), "No se pudo crear el equipo");
  if (created) {
    showToast(`Equipo "${name}" creado`);
    nameInput.value = "";
    await loadTeams();
  }
}

async function handleDeleteTeam(id) {
  const ok = await safeCall(() => Api.deleteTeam(id), "No se pudo eliminar el equipo");
  if (ok !== null || true) {
    // DELETE exitoso devuelve null (204); si hubo error, safeCall ya mostró el toast.
    await loadTeams();
  }
}

async function handleGenerateTeams() {
  const count = parseInt(document.getElementById("team-count").value, 10);
  const created = await safeCall(
    () => Api.generateTeams({ count }),
    "No se pudieron generar los equipos"
  );
  if (created) {
    showToast(`${created.length} equipos generados`);
    await loadTeams();
  }
}

// --- Tournaments ---

async function loadTournaments() {
  const tournaments = await safeCall(() => Api.getTournaments(), "No se pudieron cargar los torneos");
  state.tournaments = tournaments || [];
  renderTournamentsTable();
  populateTournamentSelects();
}

function renderTournamentsTable() {
  const tbody = document.querySelector("#tournaments-table tbody");
  const empty = document.getElementById("tournaments-empty");
  tbody.innerHTML = "";

  if (state.tournaments.length === 0) {
    empty.hidden = false;
    return;
  }
  empty.hidden = true;

  for (const t of state.tournaments) {
    const statusLabels = {
      NOT_STARTED: "No iniciado",
      IN_PROGRESS: "En progreso",
      FINISHED: "Finalizado",
    };
    const formatLabels = {
      ROUND_ROBIN: "Round Robin puro",
      HYBRID: "Round Robin + eliminación",
      NFL: "Híbrido (legacy)",
    };
    const statusClasses = {
      NOT_STARTED: "pending",
      IN_PROGRESS: "progress",
      FINISHED: "finished",
    };
    const tr = document.createElement("tr");
    tr.innerHTML = `
      <td class="tournament-name">${escapeHtml(t.name)}</td>
      <td><span class="format-pill">${escapeHtml(formatLabels[t.format?.type] ?? t.format?.type ?? "-")}</span></td>
      <td>
        <span class="status-pill status-${statusClasses[t.status] ?? "unknown"}">${statusLabels[t.status] ?? t.status ?? "-"}</span>
        ${t.championTeamName ? `<strong class="champion-inline">🏆 ${escapeHtml(t.championTeamName)}</strong>` : ""}
      </td>
      <td class="num">${t.groups?.length ?? 0}</td>
      <td class="num">${t.matches?.length ?? 0}</td>
      <td><button class="btn btn-danger btn-small" data-action="delete-tournament" data-id="${t.id}">Eliminar</button></td>
    `;
    tbody.appendChild(tr);
  }
}

async function handleCreateTournament(e) {
  e.preventDefault();
  const name = document.getElementById("t-name").value.trim();
  const type = document.getElementById("t-type").value;
  const numberOfGroups = 1;
  const maxTeamsPerGroup = parseInt(document.getElementById("t-max-teams").value, 10);
  if (!name) return;

  const dto = { name, format: { type, numberOfGroups, maxTeamsPerGroup } };
  const created = await safeCall(() => Api.createTournament(dto), "No se pudo crear el torneo");
  if (created) {
    showToast(`Torneo "${name}" creado`);
    document.getElementById("t-name").value = "";
    await loadTournaments();
  }
}

async function handleDeleteTournament(id) {
  await safeCall(() => Api.deleteTournament(id), "No se pudo eliminar el torneo");
  await loadTournaments();
  if (state.selectedTournamentId === id) {
    state.selectedTournamentId = null;
    state.groups = [];
    state.matches = [];
    renderGroups();
    renderMatchesTable();
  }
}

function populateTournamentSelects() {
  const selects = [
    document.getElementById("group-tournament-select"),
    document.getElementById("match-tournament-select"),
  ];

  for (const select of selects) {
    const previous = select.value;
    select.innerHTML = state.tournaments
      .map((t) => `<option value="${t.id}">${escapeHtml(t.name)}</option>`)
      .join("");
    if (previous && state.tournaments.some((t) => t.id === previous)) {
      select.value = previous;
    }
  }

  if (!state.selectedTournamentId && state.tournaments.length > 0) {
    state.selectedTournamentId = state.tournaments[0].id;
  }

  for (const select of selects) {
    select.value = state.selectedTournamentId ?? "";
  }
}

// --- Groups ---

async function loadGroups() {
  if (!state.selectedTournamentId) {
    state.groups = [];
    renderGroups();
    return;
  }
  const groups = await safeCall(
    () => Api.getGroups(state.selectedTournamentId),
    "No se pudieron cargar los grupos"
  );
  state.groups = groups || [];
  renderGroups();
  populateMatchGroupSelect();
}

function renderGroups() {
  const container = document.getElementById("groups-list");
  container.innerHTML = "";

  if (!state.selectedTournamentId) {
    container.innerHTML = `<p class="empty-state">Selecciona un torneo para ver sus grupos.</p>`;
    return;
  }

  if (state.groups.length === 0) {
    container.innerHTML = `<p class="empty-state">Este torneo no tiene grupos todavía.</p>`;
    return;
  }

  for (const group of state.groups) {
    const assignedIds = new Set((group.teams || []).map((t) => t.id));
    const availableTeams = state.teams.filter((t) => !assignedIds.has(t.id));

    const card = document.createElement("div");
    card.className = "group-card";
    card.innerHTML = `
      <h3>${escapeHtml(group.name)}</h3>
      <div class="team-chip-row">
        ${
          (group.teams || []).length > 0
            ? group.teams.map((t) => `<span class="team-chip">${escapeHtml(t.name)}</span>`).join("")
            : `<span class="empty-state">Sin equipos asignados</span>`
        }
      </div>
      <div class="assign-row">
        <select data-group-id="${group.id}" class="assign-select">
          ${availableTeams.map((t) => `<option value="${t.id}">${escapeHtml(t.name)}</option>`).join("")}
        </select>
        <button class="btn btn-secondary btn-small" data-action="assign-team" data-group-id="${group.id}">
          Asignar
        </button>
        <button class="btn btn-danger btn-small" data-action="delete-group" data-group-id="${group.id}">
          Eliminar grupo
        </button>
      </div>
      <div class="assign-row" style="margin-top: 10px;">
        <button class="btn btn-primary btn-small" data-action="generate-matches" data-group-id="${group.id}"
          ${(group.teams || []).length < 2 ? "disabled" : ""}>
          Generar calendario Round Robin
        </button>
        ${
          (group.teams || []).length < 2
            ? `<span class="empty-state">Necesitas al menos 2 equipos asignados</span>`
            : ""
        }
      </div>
    `;
    container.appendChild(card);
  }
}

async function handleCreateGroup(e) {
  e.preventDefault();
  if (!state.selectedTournamentId) {
    showToast("Selecciona un torneo primero", true);
    return;
  }
  const nameInput = document.getElementById("group-name");
  const name = nameInput.value.trim();
  if (!name) return;

  const created = await safeCall(
    () => Api.createGroup(state.selectedTournamentId, { name }),
    "No se pudo crear el grupo"
  );
  if (created) {
    showToast(`Grupo "${name}" creado`);
    nameInput.value = "";
    await loadGroups();
  }
}

async function handleAssignTeam(groupId) {
  const select = document.querySelector(`.assign-select[data-group-id="${groupId}"]`);
  const teamId = select?.value;
  if (!teamId) {
    showToast("No hay equipos disponibles para asignar", true);
    return;
  }

  const group = state.groups.find((g) => g.id === groupId);
  const existingIds = (group?.teams || []).map((t) => t.id);
  const teamIds = [...existingIds, teamId];

  const ok = await safeCall(
    () => Api.assignTeams(state.selectedTournamentId, groupId, teamIds),
    "No se pudo asignar el equipo"
  );
  if (ok !== undefined) {
    showToast("Equipo asignado al grupo");
    await loadGroups();
  }
}

async function handleDeleteGroup(groupId) {
  await safeCall(
    () => Api.deleteGroup(state.selectedTournamentId, groupId),
    "No se pudo eliminar el grupo"
  );
  await loadGroups();
}

async function handleGenerateMatches(groupId) {
  const ok = await safeCall(
    () => Api.generateRoundRobinMatches(state.selectedTournamentId, groupId),
    "No se pudo generar el calendario"
  );
  if (ok) {
    showToast(`Calendario generado: ${ok.length} partidos creados`);
    await loadTournaments();
    switchView("matches");
    document.getElementById("match-tournament-select").value = state.selectedTournamentId;
    await loadMatches();
  }
}

// --- Matches ---

async function loadMatches() {
  if (!state.selectedTournamentId) {
    state.matches = [];
    state.recentMatches = [];
    renderMatchesTable();
    renderRecentMatches();
    return;
  }

  const [matches, recentMatches] = await Promise.all([
    safeCall(
      () => Api.getMatches(state.selectedTournamentId),
      "No se pudieron cargar los partidos"
    ),
    safeCall(
      () => Api.getRecentMatches(state.selectedTournamentId),
      "No se pudo cargar el historial reciente"
    ),
  ]);
  state.matches = matches || [];
  state.recentMatches = recentMatches || [];
  renderMatchesTable();
  renderRecentMatches();
  renderEliminationBoard();
}

async function handleSimulateResults() {
  const tournamentId =
    state.selectedTournamentId ||
    document.getElementById("match-tournament-select").value;

  if (!tournamentId) {
    showToast("Selecciona un torneo primero", true);
    return;
  }

  state.selectedTournamentId = tournamentId;
  const matches = await safeCall(
    () => Api.simulateResults(tournamentId, { maxGoals: 5 }),
    "No se pudieron simular los resultados"
  );
  if (matches) {
    showToast("Resultados simulados y fases avanzadas automáticamente");
    await loadTournaments();
    await loadMatches();
  }
}

function selectedTournament() {
  return state.tournaments.find((t) => t.id === state.selectedTournamentId);
}

function isEliminationTournament() {
  return ["HYBRID", "NFL"].includes(selectedTournament()?.format?.type) ||
    state.matches.some((match) => match.stage === "KNOCKOUT") ||
    Boolean(selectedTournament()?.championTeamName);
}

function matchTeamName(match, side) {
  const team = match[side === "home" ? "homeTeam" : "visitorTeam"];
  return team?.name || teamName(match[side === "home" ? "homeTeamId" : "visitorTeamId"]);
}

function renderEliminationBoard() {
  const panel = document.getElementById("elimination-panel");
  const board = document.getElementById("elimination-board");
  const empty = document.getElementById("elimination-empty");
  board.innerHTML = "";

  if (!isEliminationTournament()) {
    panel.hidden = true;
    return;
  }

  panel.hidden = false;
  panel.querySelector(".champion-banner")?.remove();
  const eliminationMatches = state.matches.filter((match) => !match.groupId);
  if (eliminationMatches.length === 0) {
    empty.hidden = false;
    return;
  }
  empty.hidden = true;

  const tournament = selectedTournament();
  const champion = tournament?.championTeamName;
  const championBanner = document.createElement("div");
  championBanner.className = "champion-banner";
  championBanner.innerHTML = champion
    ? `<span>🏆 Campeón</span><strong>${escapeHtml(champion)}</strong>`
    : `<span>Campeón</span><strong>Pendiente de la final</strong>`;
  panel.querySelector(".panel-heading").after(championBanner);

  const roundCount = Math.max(1, Math.ceil(Math.log2(eliminationMatches.length + 1)));
  let offset = 0;
  for (let round = 0; round < roundCount && offset < eliminationMatches.length; round++) {
    const matchesInRound = Math.min(2 ** (roundCount - round - 1), eliminationMatches.length - offset);
    const column = document.createElement("section");
    column.className = "elimination-round";
    column.innerHTML = `<h3>${roundLabel(round, roundCount)}</h3>`;

    for (const match of eliminationMatches.slice(offset, offset + matchesInRound)) {
      const homeName = matchTeamName(match, "home");
      const visitorName = matchTeamName(match, "visitor");
      const homeScore = match.score?.homeTeamScore ?? 0;
      const visitorScore = match.score?.visitorTeamScore ?? 0;
      const homeWinner = match.winner === "HOME";
      const visitorWinner = match.winner === "VISITOR";
      const card = document.createElement("article");
      card.className = "elimination-match";
      card.innerHTML = `
        <div class="${homeWinner ? "elimination-team winner" : "elimination-team"}">
          <span>${escapeHtml(homeName)}</span><strong>${homeScore}</strong>
        </div>
        <div class="${visitorWinner ? "elimination-team winner" : "elimination-team"}">
          <span>${escapeHtml(visitorName)}</span><strong>${visitorScore}</strong>
        </div>
        <span class="elimination-status">${match.winner ? "Finalizado" : "Pendiente"}</span>
      `;
      column.appendChild(card);
    }

    board.appendChild(column);
    offset += matchesInRound;
  }
}

function roundLabel(round, roundCount) {
  if (round === roundCount - 1) return "Final";
  if (round === roundCount - 2) return "Semifinal";
  if (round === roundCount - 3) return "Cuartos de final";
  return `Ronda ${round + 1}`;
}

function teamName(teamId) {
  const team = state.teams.find((t) => t.id === teamId);
  return team ? team.name : teamId;
}

function renderMatchesTable() {
  const tbody = document.querySelector("#matches-table tbody");
  const empty = document.getElementById("matches-empty");
  tbody.innerHTML = "";

  if (!state.selectedTournamentId || state.matches.length === 0) {
    empty.hidden = false;
    renderEliminationBoard();
    return;
  }
  empty.hidden = true;

  for (const match of state.matches) {
    const homeName = teamName(match.homeTeamId);
    const visitorName = teamName(match.visitorTeamId);
    const homeScore = match.score?.homeTeamScore ?? 0;
    const visitorScore = match.score?.visitorTeamScore ?? 0;

    const tr = document.createElement("tr");
    tr.innerHTML = `
      <td class="${match.winner === "HOME" ? "winner-cell" : ""}">${escapeHtml(homeName)}</td>
      <td class="num">
        <div class="score-input-group">
          <input type="number" min="0" value="${homeScore}" data-role="home-score" data-match-id="${match.id}" />
          <span>–</span>
          <input type="number" min="0" value="${visitorScore}" data-role="visitor-score" data-match-id="${match.id}" />
        </div>
      </td>
      <td>${escapeHtml(visitorName)}</td>
      <td>
        <span class="score-badge ${match.winner ? "winner" : ""}">
          ${match.winner ? (match.winner === "HOME" ? homeName : visitorName) : "—"}
        </span>
      </td>
      <td>
        <button class="btn btn-secondary btn-small" data-action="save-score" data-match-id="${match.id}">Guardar</button>
        <button class="btn btn-danger btn-small" data-action="delete-match" data-match-id="${match.id}">Eliminar</button>
      </td>
    `;
    tbody.appendChild(tr);
  }
}

function renderRecentMatches() {
  const tbody = document.querySelector("#recent-matches-table tbody");
  const empty = document.getElementById("recent-matches-empty");
  tbody.innerHTML = "";

  if (!state.selectedTournamentId || state.recentMatches.length === 0) {
    empty.hidden = false;
    return;
  }
  empty.hidden = true;

  for (const match of state.recentMatches) {
    const homeName = matchTeamName(match, "home");
    const visitorName = matchTeamName(match, "visitor");
    const homeScore = match.score?.homeTeamScore ?? 0;
    const visitorScore = match.score?.visitorTeamScore ?? 0;
    const winnerName = match.winner === "HOME"
      ? homeName
      : match.winner === "VISITOR" ? visitorName : "—";
    const stage = match.stage === "KNOCKOUT"
      ? `Eliminación · ronda ${match.round}`
      : "Fase de grupos";
    const completedAt = match.completedAt
      ? new Date(match.completedAt).toLocaleString("es-ES")
      : "—";

    const row = document.createElement("tr");
    row.innerHTML = `
      <td>${escapeHtml(stage)}</td>
      <td>${escapeHtml(homeName)}</td>
      <td class="num">${homeScore} – ${visitorScore}</td>
      <td>${escapeHtml(visitorName)}</td>
      <td>${escapeHtml(winnerName)}</td>
      <td>${escapeHtml(completedAt)}</td>
    `;
    tbody.appendChild(row);
  }
}

function populateMatchGroupSelect() {
  const select = document.getElementById("match-group");
  select.innerHTML =
    `<option value="">Sin grupo</option>` +
    state.groups.map((g) => `<option value="${g.id}">${escapeHtml(g.name)}</option>`).join("");
}

function populateTeamSelects() {
  const homeSelect = document.getElementById("match-home");
  const visitorSelect = document.getElementById("match-visitor");
  const options = state.teams.map((t) => `<option value="${t.id}">${escapeHtml(t.name)}</option>`).join("");
  homeSelect.innerHTML = options;
  visitorSelect.innerHTML = options;
}

async function handleCreateMatch(e) {
  e.preventDefault();
  if (!state.selectedTournamentId) {
    showToast("Selecciona un torneo primero", true);
    return;
  }

  const groupId = document.getElementById("match-group").value || null;
  const homeTeamId = document.getElementById("match-home").value;
  const visitorTeamId = document.getElementById("match-visitor").value;

  if (!homeTeamId || !visitorTeamId) {
    showToast("Selecciona equipo local y visitante", true);
    return;
  }
  if (homeTeamId === visitorTeamId) {
    showToast("El equipo local y visitante no pueden ser el mismo", true);
    return;
  }

  const dto = { groupId, homeTeamId, visitorTeamId };
  const created = await safeCall(
    () => Api.createMatch(state.selectedTournamentId, dto),
    "No se pudo crear el partido"
  );
  if (created) {
    showToast("Partido creado");
    await loadMatches();
    await loadTournaments();
  }
}

async function handleSaveScore(matchId) {
  const homeInput = document.querySelector(`input[data-role="home-score"][data-match-id="${matchId}"]`);
  const visitorInput = document.querySelector(`input[data-role="visitor-score"][data-match-id="${matchId}"]`);
  const homeTeamScore = parseInt(homeInput.value, 10);
  const visitorTeamScore = parseInt(visitorInput.value, 10);

  if (Number.isNaN(homeTeamScore) || Number.isNaN(visitorTeamScore) || homeTeamScore < 0 || visitorTeamScore < 0) {
    showToast("Los marcadores deben ser números enteros no negativos", true);
    return;
  }

  const ok = await safeCall(
    () => Api.updateScore(state.selectedTournamentId, matchId, { homeTeamScore, visitorTeamScore }),
    "No se pudo actualizar el marcador"
  );
  if (ok) {
    showToast("Marcador actualizado");
    await loadMatches();
    await loadTournaments();
  }
}

async function handleDeleteMatch(matchId) {
  await safeCall(
    () => Api.deleteMatch(state.selectedTournamentId, matchId),
    "No se pudo eliminar el partido"
  );
  await loadMatches();
  await loadTournaments();
}

// --- Helpers ---

function escapeHtml(str) {
  const div = document.createElement("div");
  div.textContent = str ?? "";
  return div.innerHTML;
}

// --- Wiring de eventos ---

function initNav() {
  document.querySelectorAll(".nav-item").forEach((btn) => {
    btn.addEventListener("click", () => switchView(btn.dataset.view));
  });
}

function initApiConfig() {
  document.getElementById("api-base").addEventListener("change", checkApiHealth);
}

function initForms() {
  document.getElementById("form-team").addEventListener("submit", handleCreateTeam);
  document.getElementById("form-tournament").addEventListener("submit", handleCreateTournament);
  document.getElementById("form-group").addEventListener("submit", handleCreateGroup);
  document.getElementById("form-match").addEventListener("submit", handleCreateMatch);
}

function initTournamentSelects() {
  const groupSelect = document.getElementById("group-tournament-select");
  const matchSelect = document.getElementById("match-tournament-select");

  const onChange = async (e) => {
    state.selectedTournamentId = e.target.value || null;
    groupSelect.value = state.selectedTournamentId ?? "";
    matchSelect.value = state.selectedTournamentId ?? "";
    await Promise.all([loadGroups(), loadMatches()]);
  };

  groupSelect.addEventListener("change", onChange);
  matchSelect.addEventListener("change", onChange);
}

function initDelegatedClicks() {
  document.body.addEventListener("click", (e) => {
    const target = e.target.closest("[data-action]");
    if (!target) return;

    const action = target.dataset.action;
    switch (action) {
      case "delete-team":
        handleDeleteTeam(target.dataset.id);
        break;
      case "generate-teams":
        handleGenerateTeams();
        break;
      case "delete-tournament":
        handleDeleteTournament(target.dataset.id);
        break;
      case "assign-team":
        handleAssignTeam(target.dataset.groupId);
        break;
      case "delete-group":
        handleDeleteGroup(target.dataset.groupId);
        break;
      case "generate-matches":
        handleGenerateMatches(target.dataset.groupId);
        break;
      case "save-score":
        handleSaveScore(target.dataset.matchId);
        break;
      case "delete-match":
        handleDeleteMatch(target.dataset.matchId);
        break;
      case "simulate-results":
        handleSimulateResults();
        break;
    }
  });
}

async function init() {
  initNav();
  initApiConfig();
  initForms();
  initTournamentSelects();
  initDelegatedClicks();

  await checkApiHealth();
  await loadTeams();
  await loadTournaments();
  await loadGroups();
  await loadMatches();
}

document.addEventListener("DOMContentLoaded", init);
