import { MigrationInterface, QueryRunner } from "typeorm";

/** What happened to Jira's issues and sites: the outcomes no ticket's event holds, where the person last looked, and an index for the `jira.*` events. */
export class AddJiraActivity1796600000000 implements MigrationInterface {
    name = 'AddJiraActivity1796600000000'

    public async up(queryRunner: QueryRunner): Promise<void> {
        await queryRunner.query(`CREATE TABLE "jira_outcomes" ("id" bigserial NOT NULL, "site" text NOT NULL, "key" text, "kind" text NOT NULL, "payload" jsonb NOT NULL DEFAULT '{}'::jsonb, "at" TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT now(), CONSTRAINT "PK_jira_outcomes" PRIMARY KEY ("id"))`);
        await queryRunner.query(`CREATE INDEX "IDX_jira_outcomes_at" ON "jira_outcomes" ("at", "id")`);
        await queryRunner.query(`CREATE INDEX "IDX_jira_outcomes_issue" ON "jira_outcomes" ("site", "key", "at")`);
        await queryRunner.query(`CREATE TABLE "jira_seen" ("one" boolean NOT NULL DEFAULT true, "at" TIMESTAMP WITH TIME ZONE NOT NULL, CONSTRAINT "PK_jira_seen" PRIMARY KEY ("one"), CONSTRAINT "CK_jira_seen_one" CHECK ("one"))`);
        await queryRunner.query(`CREATE INDEX "IDX_events_jira_at" ON "events" ("at", "id") WHERE "kind" LIKE 'jira.%'`);
    }

    public async down(queryRunner: QueryRunner): Promise<void> {
        await queryRunner.query(`DROP INDEX "IDX_events_jira_at"`);
        await queryRunner.query(`DROP TABLE "jira_seen"`);
        await queryRunner.query(`DROP TABLE "jira_outcomes"`);
    }
}
