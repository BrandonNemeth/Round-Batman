using RoundBatman.Api.Dtos;
using RoundBatman.Api.Validators;
using RoundBatman.Domain.Enums;
using Xunit;

namespace RoundBatman.Api.Tests;

public class ApiValidatorTests
{
    [Theory]
    [InlineData("")]
    [InlineData("   ")]
    public void CreateTeam_RejectsEmptyName(string name)
    {
        var result = new CreateTeamDtoValidator().Validate(new CreateTeamDto(name));

        Assert.False(result.IsValid);
        Assert.Contains(result.Errors, error => error.PropertyName == nameof(CreateTeamDto.Name));
    }

    [Fact]
    public void CreateTeam_RejectsNameLongerThan100Characters()
    {
        var result = new CreateTeamDtoValidator().Validate(new CreateTeamDto(new string('a', 101)));

        Assert.False(result.IsValid);
    }

    [Theory]
    [InlineData(0)]
    [InlineData(33)]
    public void GenerateTeams_RejectsCountOutsideOneToThirtyTwo(int count)
    {
        var result = new GenerateTeamsDtoValidator().Validate(new GenerateTeamsDto(count));

        Assert.False(result.IsValid);
        Assert.Contains(result.Errors, error => error.PropertyName == nameof(GenerateTeamsDto.Count));
    }

    [Theory]
    [InlineData(1)]
    [InlineData(32)]
    public void GenerateTeams_AcceptsBoundaryCounts(int count)
    {
        var result = new GenerateTeamsDtoValidator().Validate(new GenerateTeamsDto(count));

        Assert.True(result.IsValid);
    }

    [Fact]
    public void CreateTournament_RejectsMissingName()
    {
        var dto = new CreateTournamentDto("", new TournamentFormatDto(TournamentType.HYBRID, 1, 8));

        var result = new CreateTournamentDtoValidator().Validate(dto);

        Assert.False(result.IsValid);
        Assert.Contains(result.Errors, error => error.PropertyName == nameof(CreateTournamentDto.Name));
    }

    [Theory]
    [InlineData(2, 8)]
    [InlineData(1, 1)]
    [InlineData(2, 17)]
    public void TournamentFormat_RejectsInvalidGroupConfiguration(int groups, int teamsPerGroup)
    {
        var dto = new TournamentFormatDto(TournamentType.HYBRID, groups, teamsPerGroup);

        var result = new TournamentFormatDtoValidator().Validate(dto);

        Assert.False(result.IsValid);
    }

    [Fact]
    public void TournamentFormat_AcceptsMaximumThirtyTwoTeamsInOneGroup()
    {
        var dto = new TournamentFormatDto(TournamentType.HYBRID, 1, 32);

        var result = new TournamentFormatDtoValidator().Validate(dto);

        Assert.True(result.IsValid);
    }

    [Theory]
    [InlineData(0)]
    [InlineData(21)]
    public void SimulateResults_RejectsMaxGoalsOutsideOneToTwenty(int maxGoals)
    {
        var result = new SimulateResultsDtoValidator().Validate(new SimulateResultsDto(MaxGoals: maxGoals));

        Assert.False(result.IsValid);
        Assert.Contains(result.Errors, error => error.PropertyName == nameof(SimulateResultsDto.MaxGoals));
    }

    [Fact]
    public void SimulateResults_AcceptsDefaultMaxGoals()
    {
        var result = new SimulateResultsDtoValidator().Validate(new SimulateResultsDto());

        Assert.True(result.IsValid);
    }

    [Fact]
    public void UpdateScore_RejectsNegativeGoals()
    {
        var result = new UpdateScoreDtoValidator().Validate(new UpdateScoreDto(-1, 2));

        Assert.False(result.IsValid);
        Assert.Contains(result.Errors, error => error.PropertyName == nameof(UpdateScoreDto.HomeTeamScore));
    }

    [Fact]
    public void UpdateScore_AcceptsNonNegativeGoals()
    {
        var result = new UpdateScoreDtoValidator().Validate(new UpdateScoreDto(0, 3));

        Assert.True(result.IsValid);
    }
}
