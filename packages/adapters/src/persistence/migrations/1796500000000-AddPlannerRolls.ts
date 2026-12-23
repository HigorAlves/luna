import { MigrationInterface, QueryRunner } from "typeorm";

/** The roll log: one row for each ticket the day's turn moved, so a day can say what came onto it and what left. The other indexes serve the day's reads. */
export class AddPlannerRolls1796500000000 implements MigrationInterface {
    name = 'AddPlannerRolls1796500000000'

    public async up(queryRunner: QueryRunner): Promise<void> {
        await queryRunner.query(`CREATE TABLE "planner_rolls" ("id" bigserial NOT NULL, "task_id" uuid NOT NULL, "from_day" text NOT NULL, "onto_day" text NOT NULL, "at" TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT now(), CONSTRAINT "PK_planner_rolls" PRIMARY KEY ("id"), CONSTRAINT "FK_planner_rolls_task_id" FOREIGN KEY ("task_id") REFERENCES "tasks"("id") ON DELETE CASCADE ON UPDATE NO ACTION)`);
        await queryRunner.query(`CREATE INDEX "IDX_planner_rolls_onto_day" ON "planner_rolls" ("onto_day")`);
        await queryRunner.query(`CREATE INDEX "IDX_planner_rolls_from_day" ON "planner_rolls" ("from_day")`);
        await queryRunner.query(`CREATE INDEX "IDX_planner_items_focus_day" ON "planner_items" (("value"->>'day')) WHERE "entity" = 'focus'`);
        await queryRunner.query(`CREATE INDEX "IDX_tasks_state_since" ON "tasks" ("state_since")`);
        await queryRunner.query(`CREATE INDEX "IDX_tasks_created_at" ON "tasks" ("created_at")`);
        await queryRunner.query(`CREATE INDEX "IDX_stage_runs_started_at" ON "stage_runs" ("started_at")`);
    }

    public async down(queryRunner: QueryRunner): Promise<void> {
        await queryRunner.query(`DROP INDEX "IDX_stage_runs_started_at"`);
        await queryRunner.query(`DROP INDEX "IDX_tasks_created_at"`);
        await queryRunner.query(`DROP INDEX "IDX_tasks_state_since"`);
        await queryRunner.query(`DROP INDEX "IDX_planner_items_focus_day"`);
        await queryRunner.query(`DROP TABLE "planner_rolls"`);
    }
}
