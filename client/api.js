// Cliente HTTP para Round-Batman API.

const Api = (() => {
  function baseUrl() {
    return document.getElementById("api-base").value.replace(/\/$/, "");
  }

  function connectionError() {
    return new Error(
      `No se pudo conectar con la API en ${baseUrl()}. Verifica que esté activa, que la URL sea correcta y que CORS permita este cliente.`
    );
  }

  async function request(method, path, body) {
    const url = `${baseUrl()}${path}`;
    let res;
    try {
      res = await fetch(url, {
        method,
        headers: body ? { "Content-Type": "application/json" } : undefined,
        body: body ? JSON.stringify(body) : undefined,
      });
    } catch {
      throw connectionError();
    }

    if (res.status === 204) return null;

    let data = null;
    try {
      data = await res.json();
    } catch {
      // Sin cuerpo o no-JSON; se ignora.
    }

    if (!res.ok) {
      const message = data?.title || data?.detail || `${res.status} ${res.statusText}`;
      throw new Error(message);
    }

    return data;
  }

  async function checkHealth() {
    let res;
    try {
      res = await fetch(`${baseUrl()}/health`);
    } catch {
      throw connectionError();
    }
    if (!res.ok) throw new Error(`Health check failed (${res.status})`);
    return res.text();
  }

  return {
    checkHealth,

    // Teams
    getTeams: () => request("GET", "/teams"),
    createTeam: (dto) => request("POST", "/teams", dto),
    generateTeams: (dto) => request("POST", "/teams/generate", dto),
    deleteTeam: (id) => request("DELETE", `/teams/${id}`),

    // Tournaments
    getTournaments: () => request("GET", "/tournaments"),
    getTournament: (id) => request("GET", `/tournaments/${id}`),
    createTournament: (dto) => request("POST", "/tournaments", dto),
    deleteTournament: (id) => request("DELETE", `/tournaments/${id}`),

    // Groups
    getGroups: (tournamentId) => request("GET", `/tournaments/${tournamentId}/groups`),
    createGroup: (tournamentId, dto) => request("POST", `/tournaments/${tournamentId}/groups`, dto),
    deleteGroup: (tournamentId, groupId) => request("DELETE", `/tournaments/${tournamentId}/groups/${groupId}`),
    assignTeams: (tournamentId, groupId, teamIds) =>
      request("PATCH", `/tournaments/${tournamentId}/groups/${groupId}/teams`, { teamIds }),
    generateRoundRobinMatches: (tournamentId, groupId) =>
      request("POST", `/tournaments/${tournamentId}/groups/${groupId}/generate-matches`),

    // Matches
    getMatches: (tournamentId) => request("GET", `/tournaments/${tournamentId}/matches`),
    getRecentMatches: (tournamentId) => request("GET", `/tournaments/${tournamentId}/matches/recent`),
    createMatch: (tournamentId, dto) => request("POST", `/tournaments/${tournamentId}/matches`, dto),
    updateScore: (tournamentId, matchId, dto) =>
      request("PATCH", `/tournaments/${tournamentId}/matches/${matchId}/score`, dto),
    simulateResults: (tournamentId, dto = {}) =>
      request("POST", `/tournaments/${tournamentId}/matches/simulate-results`, dto),
    deleteMatch: (tournamentId, matchId) => request("DELETE", `/tournaments/${tournamentId}/matches/${matchId}`),
  };
})();
