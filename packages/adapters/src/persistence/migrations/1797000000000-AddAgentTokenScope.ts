import { MigrationInterface, QueryRunner } from "typeorm";

/** Which tools a token of an agent opens (RFC 0019). A token made before this opens every tool, as it did. */
export class AddAgentTokenScope1797000000000 implements MigrationInterface {
    name = 'AddAgentTokenScope1797000000000'

    public async up(queryRunner: QueryRunner): Promise<void> {
        await queryRunner.query(`ALTER TABLE "agent_tokens" ADD "scope" text NOT NULL DEFAULT 'full'`);
    }

    public async down(queryRunner: QueryRunner): Promise<void> {
        await queryRunner.query(`ALTER TABLE "agent_tokens" DROP COLUMN "scope"`);
    }
}
