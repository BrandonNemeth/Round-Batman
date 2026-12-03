using FluentAssertions;
using Moq;
using RoundBatman.Domain;
using RoundBatman.Domain.Exceptions;
using RoundBatman.Domain.Enums;
using RoundBatman.Domain.Scheduling;
using RoundBatman.Repositories;
using Xunit;
using DomainMatch = RoundBatman.Domain.Match;

namespace RoundBatman.Delegates.Tests;

public class MatchDelegateTests
{
    [Fact]
    public async Task CreateAsync_WithValidTeamsInGroup_BuildsMatch_AndPersists()
    {
        var group = new Group
        {
            Id = "g1",
            Teams = new List<Team> { new() { Id = "t1", Name = "A" }, new() { Id = "t2", Name = "B" } },
        };
        var groupRepo = new Mock<IGroupRepository>();
        groupRepo.Setup(r => r.GetByIdAsync(new GroupRepositoryKey("tour1", "g1"))).ReturnsAsync(group);

        var matchRepo = new Mock<IMatchRepository>();
        matchRepo.Setup(r => r.AddAsync("tour1", It.IsAny<DomainMatch>())).ReturnsAsync((string _, DomainMatch m) => m);

        var sut = new MatchDelegate(matchRepo.Object, groupRepo.Object);

        var result = await sut.CreateAsync("tour1", "g1", "t1", "t2");

        result.HomeTeamId.Should().Be("t1");
        result.VisitorTeamId.Should().Be("t2");
    }

    [Fact]
    public async Task CreateAsync_WithoutGroupId_TeamsInAnyTournamentGroup_BuildsMatch()
    {
        var group = new Group
        {
            Id = "g1",
            Teams = new List<Team> { new() { Id = "t1", Name = "A" }, new() { Id = "t2", Name = "B" } },
        };
        var groupRepo = new Mock<IGroupRepository>();
        groupRepo.Setup(r => r.GetAllAsync("tour1")).ReturnsAsync(new List<Group> { group });

        var matchRepo = new Mock<IMatchRepository>();
        matchRepo.Setup(r => r.AddAsync("tour1", It.IsAny<DomainMatch>())).ReturnsAsync((string _, DomainMatch m) => m);

        var sut = new MatchDelegate(matchRepo.Object, groupRepo.Object);

        var result = await sut.CreateAsync("tour1", null, "t1", "t2");

        result.HomeTeamId.Should().Be("t1");
    }

    [Fact]
    public async Task CreateAsync_WithSameHomeAndVisitorTeam_ThrowsBusinessRuleException()
    {
        var groupRepo = new Mock<IGroupRepository>();
        var matchRepo = new Mock<IMatchRepository>();
        var sut = new MatchDelegate(matchRepo.Object, groupRepo.Object);

        var act = async () => await sut.CreateAsync("tour1", null, "t1", "t1");

        await act.Should().ThrowAsync<BusinessRuleException>();
    }

    [Fact]
    public async Task CreateAsync_WithTeamNotInSpecifiedGroup_ThrowsBusinessRuleException()
    {
        var group = new Group { Id = "g1", Teams = new List<Team> { new() { Id = "t1", Name = "A" } } };
        var groupRepo = new Mock<IGroupRepository>();
        groupRepo.Setup(r => r.GetByIdAsync(new GroupRepositoryKey("tour1", "g1"))).ReturnsAsync(group);
        var matchRepo = new Mock<IMatchRepository>();
        var sut = new MatchDelegate(matchRepo.Object, groupRepo.Object);

        var act = async () => await sut.CreateAsync("tour1", "g1", "t1", "t2");

        await act.Should().ThrowAsync<BusinessRuleException>();
    }

    [Fact]
    public async Task CreateAsync_WithTeamsNotInAnyTournamentGroup_ThrowsBusinessRuleException()
    {
        var groupRepo = new Mock<IGroupRepository>();
        groupRepo.Setup(r => r.GetAllAsync("tour1")).ReturnsAsync(new List<Group>());
        var matchRepo = new Mock<IMatchRepository>();
        var sut = new MatchDelegate(matchRepo.Object, groupRepo.Object);

        var act = async () => await sut.CreateAsync("tour1", null, "t1", "t2");

        await act.Should().ThrowAsync<BusinessRuleException>();
    }

    [Fact]
    public async Task UpdateScoreAsync_WithExistingMatch_SetsScoreAndPersists()
    {
        var match = new DomainMatch { Id = "m1", HomeTeamId = "t1", VisitorTeamId = "t2" };
        var matchRepo = new Mock<IMatchRepository>();
        matchRepo.Setup(r => r.GetByIdAsync("tour1", "m1")).ReturnsAsync(match);
        var groupRepo = new Mock<IGroupRepository>();
        var sut = new MatchDelegate(matchRepo.Object, groupRepo.Object);

        var result = await sut.UpdateScoreAsync("tour1", "m1", 3, 1);

        result.Score.HomeTeamScore.Should().Be(3);
        result.CompletedAt.Should().NotBeNull();
        matchRepo.Verify(r => r.UpdateAsync("tour1", match), Times.Once);
    }

    [Fact]
    public async Task UpdateScoreAsync_WhenPureRoundRobinCompletes_SavesChampionWithoutKnockout()
    {
        var teams = new List<Team>
        {
            new() { Id = "t1", Name = "Team 1" },
            new() { Id = "t2", Name = "Team 2" },
        };
        var group = new Group { Id = "g1", TournamentId = "tour1", Teams = teams };
        var match = new DomainMatch
        {
            Id = "m1",
            TournamentId = "tour1",
            GroupId = "g1",
            HomeTeamId = "t1",
            VisitorTeamId = "t2",
        };
        var tournament = new Tournament
        {
            Id = "tour1",
            Format = new TournamentFormat
            {
                Type = TournamentType.ROUND_ROBIN,
                NumberOfGroups = 1,
                MaxTeamsPerGroup = 2,
            },
            Groups = [group],
            Matches = [match],
        };
        var store = new InMemoryDataStore();
        store.Tournaments[tournament.Id] = tournament;
        var groupRepo = new GroupRepository(store);
        var matchRepo = new MatchRepository(store);
        var tournamentRepo = new TournamentRepository(store);
        var sut = new MatchDelegate(matchRepo, groupRepo, tournamentRepo);

        await sut.UpdateScoreAsync("tour1", "m1", 2, 1);

        tournament.ChampionTeamId.Should().Be("t1");
        tournament.Matches.Should().ContainSingle(match => match.Stage == MatchStage.GROUP);
        tournament.Status.Should().Be(TournamentStatus.FINISHED);
    }

    [Fact]
    public async Task UpdateScoreAsync_WithMissingMatch_ThrowsNotFoundException()
    {
        var matchRepo = new Mock<IMatchRepository>();
        matchRepo.Setup(r => r.GetByIdAsync("tour1", "missing")).ReturnsAsync((DomainMatch?)null);
        var groupRepo = new Mock<IGroupRepository>();
        var sut = new MatchDelegate(matchRepo.Object, groupRepo.Object);

        var act = async () => await sut.UpdateScoreAsync("tour1", "missing", 1, 0);

        await act.Should().ThrowAsync<NotFoundException>();
    }

    [Fact]
    public async Task GenerateRoundRobinMatchesAsync_WithFourTeams_GeneratesSixMatches()
    {
        var group = new Group
        {
            Id = "g1",
            Teams = new List<Team>
            {
                new() { Id = "t1", Name = "A" },
                new() { Id = "t2", Name = "B" },
                new() { Id = "t3", Name = "C" },
                new() { Id = "t4", Name = "D" },
            },
        };
        var groupRepo = new Mock<IGroupRepository>();
        groupRepo.Setup(r => r.GetByIdAsync(new GroupRepositoryKey("tour1", "g1"))).ReturnsAsync(group);

        var matchRepo = new Mock<IMatchRepository>();
        matchRepo.Setup(r => r.GetByGroupAsync("tour1", "g1")).ReturnsAsync(new List<DomainMatch>());
        matchRepo.Setup(r => r.AddRangeAsync("tour1", It.IsAny<List<DomainMatch>>()))
            .ReturnsAsync((string _, List<DomainMatch> m) => m);

        var sut = new MatchDelegate(matchRepo.Object, groupRepo.Object);

        var result = await sut.GenerateRoundRobinMatchesAsync("tour1", "g1");

        result.Should().HaveCount(6);
    }

    [Fact]
    public async Task GenerateRoundRobinMatchesAsync_WithLessThanTwoTeams_ThrowsBusinessRuleException()
    {
        var group = new Group { Id = "g1", Teams = new List<Team> { new() { Id = "t1", Name = "A" } } };
        var groupRepo = new Mock<IGroupRepository>();
        groupRepo.Setup(r => r.GetByIdAsync(new GroupRepositoryKey("tour1", "g1"))).ReturnsAsync(group);
        var matchRepo = new Mock<IMatchRepository>();

        var sut = new MatchDelegate(matchRepo.Object, groupRepo.Object);

        var act = async () => await sut.GenerateRoundRobinMatchesAsync("tour1", "g1");

        await act.Should().ThrowAsync<BusinessRuleException>();
    }

    [Fact]
    public async Task GenerateRoundRobinMatchesAsync_WhenMatchesAlreadyExist_ThrowsBusinessRuleException()
    {
        var group = new Group
        {
            Id = "g1",
            Teams = new List<Team> { new() { Id = "t1", Name = "A" }, new() { Id = "t2", Name = "B" } },
        };
        var groupRepo = new Mock<IGroupRepository>();
        groupRepo.Setup(r => r.GetByIdAsync(new GroupRepositoryKey("tour1", "g1"))).ReturnsAsync(group);

        var matchRepo = new Mock<IMatchRepository>();
        matchRepo.Setup(r => r.GetByGroupAsync("tour1", "g1"))
            .ReturnsAsync(new List<DomainMatch> { new() { Id = "m1", HomeTeamId = "t1", VisitorTeamId = "t2" } });

        var sut = new MatchDelegate(matchRepo.Object, groupRepo.Object);

        var act = async () => await sut.GenerateRoundRobinMatchesAsync("tour1", "g1");

        await act.Should().ThrowAsync<BusinessRuleException>();
    }

    [Fact]
    public async Task GenerateRoundRobinMatchesAsync_WithMissingGroup_ThrowsNotFoundException()
    {
        var groupRepo = new Mock<IGroupRepository>();
        groupRepo.Setup(r => r.GetByIdAsync(new GroupRepositoryKey("tour1", "missing"))).ReturnsAsync((Group?)null);
        var matchRepo = new Mock<IMatchRepository>();

        var sut = new MatchDelegate(matchRepo.Object, groupRepo.Object);

        var act = async () => await sut.GenerateRoundRobinMatchesAsync("tour1", "missing");

        await act.Should().ThrowAsync<NotFoundException>();
    }

    [Fact]
    public async Task SimulatePendingResultsAsync_BatchesResultsAndFinishesHybridTournament()
    {
        var teams = Enumerable.Range(1, 4)
            .Select(index => new Team { Id = $"t{index}", Name = $"Team {index}" })
            .ToList();
        var group = new Group { Id = "g1", TournamentId = "tour1", Teams = teams };
        var tournament = new Tournament
        {
            Id = "tour1",
            Format = new TournamentFormat
            {
                Type = TournamentType.HYBRID,
                NumberOfGroups = 1,
                MaxTeamsPerGroup = 4,
            },
            Groups = [group],
            Matches = RoundRobinScheduler.GenerateSchedule(teams)
                .Select((pairing, index) => new DomainMatch
                {
                    Id = $"m{index}",
                    TournamentId = "tour1",
                    GroupId = "g1",
                    HomeTeamId = pairing.HomeTeamId,
                    VisitorTeamId = pairing.VisitorTeamId,
                })
                .ToList(),
        };
        var store = new InMemoryDataStore();
        store.Tournaments[tournament.Id] = tournament;
        var groupRepo = new GroupRepository(store);
        var matchRepo = new MatchRepository(store);
        var tournamentRepo = new TournamentRepository(store);
        var sut = new MatchDelegate(matchRepo, groupRepo, tournamentRepo);

        var result = await sut.SimulatePendingResultsAsync("tour1", seed: 42);

        result.Should().HaveCount(7);
        result.Should().OnlyContain(match => match.IsCompleted);
        result.Should().ContainSingle(match => match.Stage == MatchStage.KNOCKOUT);
        tournament.ChampionTeamId.Should().NotBeNullOrEmpty();
        tournament.Status.Should().Be(TournamentStatus.FINISHED);
    }

    [Fact]
    public async Task UpdateScoreAsync_WhenGroupPhaseCompletes_CreatesFirstKnockoutRound()
    {
        var teams = Enumerable.Range(1, 4)
            .Select(index => new Team { Id = $"t{index}", Name = $"Team {index}" })
            .ToList();
        var group = new Group { Id = "g1", TournamentId = "tour1", Teams = teams };
        var tournament = new Tournament
        {
            Id = "tour1",
            Format = new TournamentFormat
            {
                Type = TournamentType.HYBRID,
                NumberOfGroups = 1,
                MaxTeamsPerGroup = 4,
            },
            Groups = [group],
        };
        var store = new InMemoryDataStore();
        store.Tournaments[tournament.Id] = tournament;
        var groupRepo = new GroupRepository(store);
        var matchRepo = new MatchRepository(store);
        var tournamentRepo = new TournamentRepository(store);
        var scheduled = RoundRobinScheduler.GenerateSchedule(teams)
            .Select((pairing, index) =>
            {
                var match = new DomainMatch
                {
                    Id = $"m{index}",
                    TournamentId = "tour1",
                    GroupId = "g1",
                    HomeTeamId = pairing.HomeTeamId,
                    VisitorTeamId = pairing.VisitorTeamId,
                };
                match.Score.SetResult(pairing.HomeTeamId == "t1" ? 3 : 0, 0);
                return match;
            });
        tournament.Matches.AddRange(scheduled);
        var pending = new DomainMatch
        {
            Id = "pending",
            TournamentId = "tour1",
            GroupId = "g1",
            HomeTeamId = "t1",
            VisitorTeamId = "t2",
        };
        pending.Score.SetResult(2, 0);
        tournament.Matches.Add(pending);

        var sut = new MatchDelegate(matchRepo, groupRepo, tournamentRepo);

        await sut.UpdateScoreAsync("tour1", "pending", 2, 1);

        tournament.Matches.Should().ContainSingle(match => match.Stage == MatchStage.KNOCKOUT && match.Round == 1);
    }
}
