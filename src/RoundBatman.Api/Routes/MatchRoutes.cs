using RoundBatman.Api.Dtos;
using RoundBatman.Api.Extensions;
using RoundBatman.Delegates;
using RoundBatman.Domain;

namespace RoundBatman.Api.Routes;

public static class MatchRoutes
{
    public static void MapMatchRoutes(this WebApplication app)
    {
        var group = app.MapGroup("/tournaments/{tournamentId}/matches");

        group.MapGet("/", async (string tournamentId, IMatchDelegate matchDelegate, IGroupDelegate groupDelegate) =>
        {
            var matches = await matchDelegate.GetAllAsync(tournamentId);
            var teamsById = await BuildTeamsByIdAsync(tournamentId, groupDelegate);

            return Results.Ok(matches.Select(m => m.ToDto(
                teamsById.GetValueOrDefault(m.HomeTeamId),
                teamsById.GetValueOrDefault(m.VisitorTeamId))));
        });

        group.MapGet("/recent", async (
            string tournamentId, IMatchDelegate matchDelegate, IGroupDelegate groupDelegate) =>
        {
            var matches = await matchDelegate.GetRecentCompletedAsync(tournamentId);
            var teamsById = await BuildTeamsByIdAsync(tournamentId, groupDelegate);

            return Results.Ok(matches.Select(match => match.ToDto(
                teamsById.GetValueOrDefault(match.HomeTeamId),
                teamsById.GetValueOrDefault(match.VisitorTeamId))));
        });

        group.MapGet("/{matchId}", async (
            string tournamentId, string matchId, IMatchDelegate matchDelegate, IGroupDelegate groupDelegate) =>
        {
            var match = await matchDelegate.GetByIdAsync(tournamentId, matchId);
            if (match is null)
                return Results.NotFound();

            var teamsById = await BuildTeamsByIdAsync(tournamentId, groupDelegate);
            return Results.Ok(match.ToDto(
                teamsById.GetValueOrDefault(match.HomeTeamId),
                teamsById.GetValueOrDefault(match.VisitorTeamId)));
        });

        group.MapPost("/", async (
            string tournamentId, CreateMatchDto dto, IMatchDelegate matchDelegate, IGroupDelegate groupDelegate) =>
        {
            var match = await matchDelegate.CreateAsync(tournamentId, dto.GroupId, dto.HomeTeamId, dto.VisitorTeamId);
            var teamsById = await BuildTeamsByIdAsync(tournamentId, groupDelegate);

            return Results.Created(
                $"/tournaments/{tournamentId}/matches/{match.Id}",
                match.ToDto(teamsById.GetValueOrDefault(match.HomeTeamId), teamsById.GetValueOrDefault(match.VisitorTeamId)));
        })
        .AddEndpointFilter<ValidationFilter<CreateMatchDto>>();

        group.MapPatch("/{matchId}/score", async (
            string tournamentId, string matchId, UpdateScoreDto dto,
            IMatchDelegate matchDelegate, IGroupDelegate groupDelegate) =>
        {
            var updated = await matchDelegate.UpdateScoreAsync(tournamentId, matchId, dto.HomeTeamScore, dto.VisitorTeamScore);
            var teamsById = await BuildTeamsByIdAsync(tournamentId, groupDelegate);

            return Results.Ok(updated.ToDto(
                teamsById.GetValueOrDefault(updated.HomeTeamId),
                teamsById.GetValueOrDefault(updated.VisitorTeamId)));
        })
        .AddEndpointFilter<ValidationFilter<UpdateScoreDto>>();

        group.MapPost("/simulate-results", async (
            string tournamentId, SimulateResultsDto dto, IMatchDelegate matchDelegate,
            IGroupDelegate groupDelegate) =>
        {
            var matches = await matchDelegate.SimulatePendingResultsAsync(
                tournamentId, dto.Seed, dto.MaxGoals);
            var teamsById = await BuildTeamsByIdAsync(tournamentId, groupDelegate);
            return Results.Ok(matches.Select(match => match.ToDto(
                teamsById.GetValueOrDefault(match.HomeTeamId),
                teamsById.GetValueOrDefault(match.VisitorTeamId))));
        })
        .AddEndpointFilter<ValidationFilter<SimulateResultsDto>>();

        group.MapDelete("/{matchId}", async (string tournamentId, string matchId, IMatchDelegate matchDelegate) =>
            await matchDelegate.DeleteAsync(tournamentId, matchId) ? Results.NoContent() : Results.NotFound());
    }


    private static async Task<Dictionary<string, Team>> BuildTeamsByIdAsync(
        string tournamentId, IGroupDelegate groupDelegate)
    {
        var groups = await groupDelegate.GetAllAsync(tournamentId);
        return groups
            .SelectMany(group => group.Teams)
            .GroupBy(t => t.Id)
            .ToDictionary(g => g.Key, g => g.First());
    }
}
