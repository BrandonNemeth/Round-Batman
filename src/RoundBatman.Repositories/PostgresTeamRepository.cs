using Microsoft.EntityFrameworkCore;
using Npgsql;
using RoundBatman.Domain;
using RoundBatman.Domain.Exceptions;

namespace RoundBatman.Repositories;

public class PostgresTeamRepository(RoundBatmanDbContext db) : ITeamRepository
{
    public Task<List<Team>> GetAllAsync() =>
        db.Teams.AsNoTracking().OrderBy(team => team.Name).ToListAsync();

    public Task<Team?> GetByIdAsync(string id) =>
        db.Teams.FindAsync(id).AsTask();

    public async Task<Team> AddAsync(Team team)
    {
        db.Teams.Add(team);

        try
        {
            await db.SaveChangesAsync();
        }
        catch (DbUpdateException exception)
            when (exception.InnerException is PostgresException
            {
                SqlState: PostgresErrorCodes.UniqueViolation,
                ConstraintName: "IX_Teams_Name",
            })
        {
            // The insert failed, so detach the entity before the caller retries
            // with another name; otherwise EF Core would try to insert it again.
            db.Entry(team).State = EntityState.Detached;
            throw new DuplicateTeamNameException(team.Name);
        }

        return team;
    }

    public async Task UpdateAsync(Team team)
    {
        db.Teams.Update(team);
        await db.SaveChangesAsync();
    }

    public async Task<bool> DeleteAsync(string id)
    {
        var team = await db.Teams.FindAsync(id);
        if (team is null) return false;

        db.Teams.Remove(team);
        await db.SaveChangesAsync();
        return true;
    }
}
