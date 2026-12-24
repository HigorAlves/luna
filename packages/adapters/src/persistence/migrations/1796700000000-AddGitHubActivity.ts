import { MigrationInterface, QueryRunner } from "typeorm";

/** What happened on the pull requests, as the machine saw it between two polls, and where the person last looked. */
export class AddGitHubActivity1796700000000 implements MigrationInterface {
    name = 'AddGitHubActivity1796700000000'

    public async up(queryRunner: QueryRunner): Promise<void> {
        await queryRunner.query(`CREATE TABLE "github_activity" ("id" bigserial NOT NULL, "at" TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT now(), "kind" text NOT NULL, "repo" text NOT NULL, "number" integer NOT NULL, "title" text NOT NULL, "url" text NOT NULL, "actor" text, "payload" jsonb NOT NULL DEFAULT '{}'::jsonb, CONSTRAINT "PK_github_activity" PRIMARY KEY ("id"))`);
        await queryRunner.query(`CREATE INDEX "IDX_github_activity_at" ON "github_activity" ("at", "id")`);
        await queryRunner.query(`CREATE INDEX "IDX_github_activity_pr" ON "github_activity" (lower("repo"), "number", "at")`);
        await queryRunner.query(`CREATE TABLE "github_seen" ("one" boolean NOT NULL DEFAULT true, "at" TIMESTAMP WITH TIME ZONE NOT NULL, CONSTRAINT "PK_github_seen" PRIMARY KEY ("one"), CONSTRAINT "CK_github_seen_one" CHECK ("one"))`);
    }

    public async down(queryRunner: QueryRunner): Promise<void> {
        await queryRunner.query(`DROP TABLE "github_seen"`);
        await queryRunner.query(`DROP INDEX "IDX_github_activity_pr"`);
        await queryRunner.query(`DROP INDEX "IDX_github_activity_at"`);
        await queryRunner.query(`DROP TABLE "github_activity"`);
    }
}
