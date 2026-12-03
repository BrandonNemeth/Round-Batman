using RoundBatman.Domain;
using RoundBatman.Domain.Enums;
using RoundBatman.Domain.Exceptions;

namespace RoundBatman.Repositories;

public class MatchRepository(InMemoryDataStore store) : IMatchRepository
{
    private Tournament GetTournamentOrThrow(string tournamentId) =>
        store.Tournaments.GetValueOrDefault(tournamentId)
            ?? throw new NotFoundException($"Tournament {tournamentId} not found.");

    public Task<List<Match>> GetAllAsync(string tournamentId) =>
        Task.FromResult(GetTournamentOrThrow(tournamentId).Matches);

    public Task<List<Match>> GetRecentCompletedAsync(string tournamentId, int limit = 20) =>
        Task.FromResult(GetTournamentOrThrow(tournamentId).Matches
            .Where(match => match.CompletedAt.HasValue)
            .OrderByDescending(match => match.CompletedAt)
            .ThenBy(match => match.Id, StringComparer.Ordinal)
            .Take(limit)
            .ToList());

    public Task<List<Match>> GetByGroupAsync(string tournamentId, string groupId) =>
        Task.FromResult(GetTournamentOrThrow(tournamentId).Matches
            .Where(m => m.GroupId == groupId).ToList());

    public Task<List<Match>> GetByStageAndRoundAsync(string tournamentId, MatchStage stage, int round) =>
        Task.FromResult(GetTournamentOrThrow(tournamentId).Matches
            .Where(m => m.Stage == stage && m.Round == round).ToList());

    public Task<Match?> GetByIdAsync(string tournamentId, string matchId) =>
        Task.FromResult(GetTournamentOrThrow(tournamentId).Matches
            .FirstOrDefault(m => m.Id == matchId));

    public Task<Match> AddAsync(string tournamentId, Match match)
    {
        var tournament = GetTournamentOrThrow(tournamentId);
        match.TournamentId = tournamentId;
        tournament.Matches.Add(match);
        return Task.FromResult(match);
    }

    public Task<List<Match>> AddRangeAsync(string tournamentId, List<Match> matches)
    {
        var tournament = GetTournamentOrThrow(tournamentId);
        foreach (var match in matches)
            match.TournamentId = tournamentId;
        tournament.Matches.AddRange(matches);
        return Task.FromResult(matches);
    }

    public Task<bool> DeleteAsync(string tournamentId, string matchId)
    {
        var tournament = GetTournamentOrThrow(tournamentId);
        var removed = tournament.Matches.RemoveAll(m => m.Id == matchId) > 0;
        return Task.FromResult(removed);
    }

    public Task UpdateAsync(string tournamentId, Match match)
    {
        var tournament = GetTournamentOrThrow(tournamentId);
        var index = tournament.Matches.FindIndex(m => m.Id == match.Id);
        if (index >= 0) tournament.Matches[index] = match;
        return Task.CompletedTask;
    }

    public Task UpdateRangeAsync(string tournamentId, List<Match> matches)
    {
        var tournament = GetTournamentOrThrow(tournamentId);
        foreach (var match in matches)
        {
            match.TournamentId = tournamentId;
            var index = tournament.Matches.FindIndex(existing => existing.Id == match.Id);
            if (index >= 0) tournament.Matches[index] = match;
        }
        return Task.CompletedTask;
    }
}
