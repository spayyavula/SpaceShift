namespace SpaceShift.Core.Models;

public enum MigrationPhase
{
    Pending,
    Copying,
    Verifying,
    Switching,
    Complete,
    Failed,
    RolledBack
}
