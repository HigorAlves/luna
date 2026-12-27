import { MigrationInterface, QueryRunner } from "typeorm";

/** The change sets (RFC 0018): what a session and a person agreed on about tickets, until the person applies it, and what became of it. */
export class AddChangeSets1796800000000 implements MigrationInterface {
    name = 'AddChangeSets1796800000000'

    public async up(queryRunner: QueryRunner): Promise<void> {
        await queryRunner.query(`CREATE TABLE "change_sets" ("id" uuid NOT NULL, "state" text NOT NULL, "source_id" text NOT NULL, "value" jsonb NOT NULL, "created_at" TIMESTAMP WITH TIME ZONE NOT NULL, "decided_at" TIMESTAMP WITH TIME ZONE, CONSTRAINT "PK_change_sets" PRIMARY KEY ("id"))`);
        await queryRunner.query(`CREATE INDEX "IDX_change_sets_source" ON "change_sets" ("source_id", "created_at")`);
        await queryRunner.query(`CREATE INDEX "IDX_change_sets_state" ON "change_sets" ("state", "created_at")`);
    }

    public async down(queryRunner: QueryRunner): Promise<void> {
        await queryRunner.query(`DROP INDEX "IDX_change_sets_state"`);
        await queryRunner.query(`DROP INDEX "IDX_change_sets_source"`);
        await queryRunner.query(`DROP TABLE "change_sets"`);
    }
}
