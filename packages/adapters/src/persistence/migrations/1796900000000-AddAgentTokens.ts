import { MigrationInterface, QueryRunner } from "typeorm";

/** The limited tokens of agents (RFC 0018), by the digest of each. */
export class AddAgentTokens1796900000000 implements MigrationInterface {
    name = 'AddAgentTokens1796900000000'

    public async up(queryRunner: QueryRunner): Promise<void> {
        await queryRunner.query(`CREATE TABLE "agent_tokens" ("id" uuid NOT NULL, "hash" text NOT NULL, "label" text NOT NULL, "session" text, "created_at" TIMESTAMP WITH TIME ZONE NOT NULL, "expires_at" TIMESTAMP WITH TIME ZONE NOT NULL, "last_used_at" TIMESTAMP WITH TIME ZONE, CONSTRAINT "PK_agent_tokens" PRIMARY KEY ("id"), CONSTRAINT "UQ_agent_tokens_hash" UNIQUE ("hash"))`);
    }

    public async down(queryRunner: QueryRunner): Promise<void> {
        await queryRunner.query(`DROP TABLE "agent_tokens"`);
    }
}
