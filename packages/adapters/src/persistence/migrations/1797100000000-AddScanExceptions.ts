import { MigrationInterface, QueryRunner } from "typeorm";

/** What a person accepted of the security scan in a project (RFC 0021), by the match keys of the finding. */
export class AddScanExceptions1797100000000 implements MigrationInterface {
    name = 'AddScanExceptions1797100000000'

    public async up(queryRunner: QueryRunner): Promise<void> {
        await queryRunner.query(`CREATE TABLE "scan_exceptions" ("id" uuid NOT NULL, "project" text NOT NULL, "keys" text array NOT NULL, "kind" text NOT NULL, "reason" text NOT NULL, "tool" text NOT NULL, "rule" text NOT NULL, "path" text NOT NULL, "title" text NOT NULL, "task_id" uuid, "created_at" TIMESTAMP WITH TIME ZONE NOT NULL, CONSTRAINT "PK_scan_exceptions" PRIMARY KEY ("id"))`);
        await queryRunner.query(`CREATE INDEX "IDX_scan_exceptions_project" ON "scan_exceptions" ("project", "created_at")`);
    }

    public async down(queryRunner: QueryRunner): Promise<void> {
        await queryRunner.query(`DROP INDEX "IDX_scan_exceptions_project"`);
        await queryRunner.query(`DROP TABLE "scan_exceptions"`);
    }
}
