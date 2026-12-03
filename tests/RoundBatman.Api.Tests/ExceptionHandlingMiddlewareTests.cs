using System.Text.Json;
using Microsoft.AspNetCore.Http;
using Microsoft.Extensions.Logging.Abstractions;
using RoundBatman.Api.Extensions;
using RoundBatman.Domain.Exceptions;
using Xunit;

namespace RoundBatman.Api.Tests;

public class ExceptionHandlingMiddlewareTests
{
    [Fact]
    public async Task NotFoundException_ReturnsProblemDetails404()
    {
        var context = await InvokeAsync(new NotFoundException("Tournament not found."));

        await AssertProblemAsync(context, StatusCodes.Status404NotFound, "Resource Not Found", "Tournament not found.");
    }

    [Fact]
    public async Task BusinessRuleException_ReturnsProblemDetails422()
    {
        var context = await InvokeAsync(new BusinessRuleException("Tournament already finished."));

        await AssertProblemAsync(context, StatusCodes.Status422UnprocessableEntity, "Business Rule Violation", "Tournament already finished.");
    }

    [Fact]
    public async Task DuplicateTeamNameException_ReturnsProblemDetails409()
    {
        var context = await InvokeAsync(new DuplicateTeamNameException("Gothica FC"));

        await AssertProblemAsync(context, StatusCodes.Status409Conflict, "Duplicate Team Name", "A team named 'Gothica FC' already exists.");
    }

    [Fact]
    public async Task ArgumentException_ReturnsProblemDetails400()
    {
        var context = await InvokeAsync(new ArgumentException("Invalid score."));

        await AssertProblemAsync(context, StatusCodes.Status400BadRequest, "Invalid Request", "Invalid score.");
    }

    [Fact]
    public async Task UnexpectedException_ReturnsProblemDetails500WithoutInternalDetails()
    {
        var context = await InvokeAsync(new InvalidOperationException("Database connection string leaked."));

        await AssertProblemAsync(
            context,
            StatusCodes.Status500InternalServerError,
            "Internal Server Error",
            "An unexpected error occurred.");
    }

    private static async Task<HttpContext> InvokeAsync(Exception exception)
    {
        var context = new DefaultHttpContext();
        context.Response.Body = new MemoryStream();
        var middleware = new ExceptionHandlingMiddleware(
            _ => throw exception,
            NullLogger<ExceptionHandlingMiddleware>.Instance);

        await middleware.InvokeAsync(context);

        context.Response.Body.Position = 0;
        return context;
    }

    private static async Task AssertProblemAsync(HttpContext context, int statusCode, string title, string detail)
    {
        Assert.Equal(statusCode, context.Response.StatusCode);
        Assert.Equal("application/problem+json", context.Response.ContentType);

        using var document = await JsonDocument.ParseAsync(context.Response.Body);
        var root = document.RootElement;
        Assert.Equal(title, root.GetProperty("title").GetString());
        Assert.Equal(statusCode, root.GetProperty("status").GetInt32());
        Assert.Equal(detail, root.GetProperty("detail").GetString());
    }
}
