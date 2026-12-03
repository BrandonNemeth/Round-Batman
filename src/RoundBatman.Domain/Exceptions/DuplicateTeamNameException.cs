namespace RoundBatman.Domain.Exceptions;

/// <summary>
/// The database rejected a team name because another request inserted it first.
/// </summary>
public class DuplicateTeamNameException(string name)
    : Exception($"A team named '{name}' already exists.");
