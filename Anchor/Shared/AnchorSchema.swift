//
//  AnchorSchema.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//

import Foundation
import SwiftData

/// Version 1.0.0 of the stored data: the model types as they are now.
///
/// Its models are the live types, not copies. A version 2 needs frozen copies
/// of them here, as they were at 1.0.0, before the live types change.
nonisolated enum AnchorSchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [Habit.self, HabitAnchor.self, Completion.self, DayOverride.self, HabitPause.self, HabitSkip.self]
    }
}

/// The versions of the stored data, oldest first, and the steps between them.
/// There is one version so far, so there are no steps.
nonisolated enum AnchorMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [AnchorSchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}
